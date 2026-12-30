"""Partitioned telemetry storage: spool, upload, sync, and SQLite projection (#450).

Objects are single-line JSONL at `<prefix>dt=YYYY-MM-DD/<source>/<record-id>.jsonl`,
one per record, so concurrent writers never collide and the layout suits a
BigQuery external table. Every record passes schema validation and the secret
scan before it is written anywhere; failures name rules, never values.
"""
from __future__ import annotations

from collections import Counter
from collections.abc import Callable, Iterable, Mapping
from datetime import datetime, timedelta, timezone
import hashlib
import json
from pathlib import Path
import os
import re
import shutil
import sqlite3
import subprocess
import tempfile
from typing import Any, Protocol
import urllib.parse

from . import Record, Redactor, time as parse_time, validate_telemetry_record

CONFIG = Path(".agents/telemetry/storage.json")
BACKENDS = ("branch", "local", "gcs")
LOCAL_KEYS = ("backend", "bucket", "project")
UPLOADED = "uploaded.json"
PARTITION = re.compile(r"dt=(\d{4}-\d{2}-\d{2})")
BRANCH_PATH = re.compile(r"dt=\d{4}-\d{2}-\d{2}/[a-z0-9-]+/[A-Za-z0-9%._-]+\.jsonl")
WINDOW = re.compile(r"(\d+)([hdw])")
UNITS = {"h": "hours", "d": "days", "w": "weeks"}
MAX_NAME = 200
SOURCE_NAMES = ("t3-code", "claude-code", "codex", "antigravity", "agentctl", "github-actions")
AUTH_HINTS = ("not logged in", "reauthentication", "gcloud auth login", "401", "anonymous caller", "credentials", "permission", "403")


class StorageError(ValueError):
    """Actionable failure (never contains secret values)."""


# ------------------------------------------------------------------ config

def load_config(root: Path, *, environ: Mapping[str, str] | None = None, local: Mapping[str, Any] | None = None) -> dict[str, Any]:
    """Resolve the sink from the tracked defaults and the instance identity.

    `local` is the `telemetry` section of .agents/instance.local.json
    (backend, bucket, project). For gcs the bucket comes from
    AGENT_TELEMETRY_BUCKET, then `local`, then the tracked gcs section.
    """
    environ = environ or {}
    try:
        config = json.loads((root / CONFIG).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise StorageError(f"cannot read {CONFIG}: {error}") from error
    overrides = {key: value.strip() for key, value in (local or {}).items()
                 if key in LOCAL_KEYS and isinstance(value, str) and value.strip()}
    backend = overrides.get("backend", config.get("backend"))
    if backend not in BACKENDS:
        raise StorageError(f"unsupported telemetry backend {backend!r}; use one of {', '.join(BACKENDS)}")
    prefix = str(config.get("prefix") or "")
    if not prefix.endswith("/") or prefix.startswith("/"):
        raise StorageError(f"{CONFIG}: prefix must be relative and end with '/'")
    section = config.get(backend)
    if not isinstance(section, dict):
        raise StorageError(f"{CONFIG}: backend {backend!r} needs a {backend!r} section")
    resolved: dict[str, Any] = {"backend": backend, "prefix": prefix}
    if backend == "branch":
        resolved.update(remote=section["remote"], branch=section["name"])
    elif backend == "local":
        resolved["directory"] = (root / section["directory"]).resolve()
    else:
        variable = section.get("bucket_override_env", "AGENT_TELEMETRY_BUCKET")
        bucket = (environ.get(variable) or "").strip() or overrides.get("bucket") or section.get("bucket")
        if not bucket:
            raise StorageError(f"telemetry bucket is not configured: set {variable} or telemetry.bucket in "
                               ".agents/instance.local.json (./foodsavr setup)")
        resolved["bucket"] = str(bucket).removeprefix("gs://").strip("/")
        resolved["project"] = overrides.get("project") or section.get("project")
    return resolved


def parse_since(value: str | None, now: datetime | None = None) -> datetime | None:
    """`7d`, `24h`, `2w`, an ISO date or timestamp, or `all`/empty for no bound."""
    if value is None or value.strip() in ("", "all"):
        return None
    now = now or datetime.now(timezone.utc)
    if match := WINDOW.fullmatch(value.strip()):
        return now - timedelta(**{UNITS[match[2]]: int(match[1])})
    try:
        moment = datetime.fromisoformat(value.strip())
    except ValueError as error:
        raise StorageError(f"invalid --since {value!r}: use 24h, 7d, 2w, an ISO date, or all") from error
    return moment if moment.tzinfo else moment.replace(tzinfo=timezone.utc)


# ---------------------------------------------------------------- objects

def partition(record: Mapping[str, Any]) -> str:
    stamp = parse_time(record.get("started_at")) or parse_time(record.get("recorded_at"))
    if stamp is None:
        raise StorageError("record has no parseable started_at or recorded_at")
    return f"dt={stamp.date().isoformat()}"


def object_key(record: Mapping[str, Any], prefix: str) -> str:
    record_id = str(record["record_id"])
    name = urllib.parse.quote(record_id, safe="-._")
    if len(name) > MAX_NAME:
        name = f"{name[:150]}-{hashlib.sha256(record_id.encode()).hexdigest()[:16]}"
    return f"{prefix}{partition(record)}/{record['source']}/{name}.jsonl"


def dump(record: Mapping[str, Any]) -> str:
    return json.dumps(record, ensure_ascii=False, separators=(",", ":"), sort_keys=True, allow_nan=False)


def newer(record: Mapping[str, Any], other: Mapping[str, Any] | None) -> bool:
    if other is None:
        return True
    epoch = datetime.min.replace(tzinfo=timezone.utc)
    return (parse_time(record.get("recorded_at")) or epoch) >= (parse_time(other.get("recorded_at")) or epoch)


def check(record: Any, redactor: Redactor) -> str | None:
    """Why the record cannot be stored (rule or field names only), or None."""
    if not isinstance(record, dict):
        return "not a JSON object"
    try:
        line = dump(record)
    except (TypeError, ValueError):
        return "not serializable as strict JSON"
    if hits := redactor.scan(line):
        return f"secret rules matched: {', '.join(sorted(set(hits)))}"
    if errors := validate_telemetry_record(record):
        return f"invalid: {'; '.join(errors[:3])}"
    return None


def serialize(records: Iterable[Record], redactor: Redactor, prefix: str) -> dict[str, bytes]:
    """Object key -> JSONL bytes. Aborts the whole batch when any record fails."""
    latest: dict[str, Record] = {}
    problems: list[str] = []
    for index, record in enumerate(records):
        if reason := check(record, redactor):
            source = record.get("source") if isinstance(record, dict) else None
            problems.append(f"record {index} ({source if source in SOURCE_NAMES else '?'}): {reason}")
            continue
        key = object_key(record, prefix)
        if newer(record, latest.get(key)):
            latest[key] = record
    if problems:
        raise StorageError("telemetry redaction aborted (fail closed): " + "; ".join(problems[:10])
                           + ("" if len(problems) <= 10 else f"; +{len(problems) - 10} more"))
    return {key: (dump(record) + "\n").encode("utf-8") for key, record in sorted(latest.items())}


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def write_atomic(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.tmp")
    temporary.write_bytes(data)
    temporary.replace(path)


def spool(cache: Path, entries: Mapping[str, bytes]) -> list[str]:
    """Write changed objects into the local cache; return their keys."""
    changed = []
    for key, data in entries.items():
        path = cache / key
        if not path.is_file() or path.read_bytes() != data:
            write_atomic(path, data)
            changed.append(key)
    return changed


def load_uploaded(cache: Path) -> dict[str, dict[str, str]]:
    try:
        value = json.loads((cache / UPLOADED).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return value if isinstance(value, dict) else {}


def save_uploaded(cache: Path, value: Mapping[str, Mapping[str, str]]) -> None:
    write_atomic(cache / UPLOADED, (json.dumps(value, indent=2, sort_keys=True) + "\n").encode("utf-8"))


def cached_files(cache: Path, prefix: str, partitions: Iterable[str] | None = None) -> list[Path]:
    base = cache / prefix
    names = sorted(partitions) if partitions is not None else ["dt=*"]
    return sorted(path for name in names for path in base.glob(f"{name}/*/*.jsonl") if path.is_file())


# -------------------------------------------------------------- transports

class Transport(Protocol):
    target: str

    def push(self, cache: Path, prefix: str, keys: list[str]) -> None: ...

    def pull(self, cache: Path, prefix: str, since: str | None) -> list[str]: ...


def partitions_of(keys: Iterable[str], prefix: str) -> list[str]:
    return sorted({key[len(prefix):].split("/", 1)[0] for key in keys})


def in_window(name: str, since: str | None) -> bool:
    match = PARTITION.fullmatch(name)
    return bool(match) and (since is None or match[1] >= since)


class Gcloud:
    """Thin `gcloud storage` wrapper: timeouts, no prompts, actionable errors."""

    def __init__(self, project: str | None = None, executable: str | None = None) -> None:
        self.project = project
        self.executable = executable or shutil.which("gcloud")

    def available(self) -> bool:
        return bool(self.executable)

    def run(self, args: list[str], timeout: int = 60) -> subprocess.CompletedProcess[str]:
        if not self.executable:
            raise StorageError("gcloud not found on PATH; install the Google Cloud CLI (https://cloud.google.com/sdk/docs/install) then run `gcloud auth login`")
        command = [self.executable, *args]
        if self.project and args[:1] == ["storage"]:
            command += ["--project", self.project]
        try:
            return subprocess.run(command, capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL, check=False,
                                  env={**os.environ, "CLOUDSDK_CORE_DISABLE_PROMPTS": "1"})
        except subprocess.TimeoutExpired as error:
            raise StorageError(f"gcloud timed out after {timeout}s ({' '.join(args[:3])}); check the network") from error
        except OSError as error:
            raise StorageError(f"cannot run gcloud: {error}") from error

    def check(self, result: subprocess.CompletedProcess[str], action: str) -> subprocess.CompletedProcess[str]:
        if result.returncode == 0:
            return result
        detail = " ".join((result.stderr or "").split())[:300]
        lowered = detail.lower()
        if any(hint in lowered for hint in AUTH_HINTS):
            raise StorageError(f"{action} failed: not authenticated or not permitted; run `gcloud auth login` (an account with storage access to the project). {detail}")
        raise StorageError(f"{action} failed: {detail or 'gcloud exited ' + str(result.returncode)}")

    def authenticated(self) -> bool:
        try:
            result = self.run(["auth", "list", "--filter=status:ACTIVE", "--format=value(account)"], timeout=10)
        except StorageError:
            return False
        return result.returncode == 0 and bool(result.stdout.strip())

    def list(self, uri: str) -> list[str]:
        result = self.run(["storage", "ls", uri], timeout=30)
        if result.returncode != 0 and "matched no objects" in (result.stderr or "").lower():
            return []
        return [line.strip() for line in self.check(result, "list").stdout.splitlines() if line.strip()]


def ensure_auth(gcloud: Gcloud) -> None:
    if not gcloud.available():
        gcloud.run(["version"])  # raises the actionable "not found" error
    if not gcloud.authenticated():
        raise StorageError("gcloud has no active account; run `gcloud auth login` (or `gcloud auth application-default login` for tooling)")


class GcsTransport:
    """`gcloud storage rsync` per day partition; only adds or updates objects."""

    def __init__(self, config: Mapping[str, Any], gcloud: Gcloud | None = None) -> None:
        self.bucket = config["bucket"]
        self.gcloud = gcloud or Gcloud(config.get("project"))
        self.target = f"gcs:{self.bucket}"

    def rsync(self, source: str, destination: str, action: str) -> None:
        self.gcloud.check(self.gcloud.run(["storage", "rsync", "--recursive", "--checksums-only", source, destination],
                                          timeout=600), action)

    def push(self, cache: Path, prefix: str, keys: list[str]) -> None:
        ensure_auth(self.gcloud)
        for name in partitions_of(keys, prefix):
            self.rsync(str(cache / prefix / name), f"gs://{self.bucket}/{prefix}{name}", "telemetry upload")

    def pull(self, cache: Path, prefix: str, since: str | None) -> list[str]:
        ensure_auth(self.gcloud)
        names = sorted({match[0] for line in self.gcloud.list(f"gs://{self.bucket}/{prefix}")
                        if (match := PARTITION.search(line.rstrip("/").rsplit("/", 1)[-1]))})
        selected = [name for name in names if in_window(name, since)]
        for name in selected:
            local = cache / prefix / name
            local.mkdir(parents=True, exist_ok=True)
            self.rsync(f"gs://{self.bucket}/{prefix}{name}", str(local), "telemetry sync")
        return selected


Runner = Callable[..., subprocess.CompletedProcess[str]]


# Variables a calling hook may export that would redirect git to another repository.
REPOSITORY_ENV = ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY", "GIT_COMMON_DIR",
                  "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_PREFIX", "GIT_QUARANTINE_PATH")


def run_git(args: list[str], *, input: str | None = None, env: Mapping[str, str] | None = None,
            timeout: int = 300) -> subprocess.CompletedProcess[str]:
    import os

    base = {key: value for key, value in os.environ.items() if key not in REPOSITORY_ENV}
    try:
        return subprocess.run(["git", *args], input=input, capture_output=True, text=True, timeout=timeout,
                              check=False, env={**base, "GIT_TERMINAL_PROMPT": "0", **(env or {})})
    except (OSError, subprocess.TimeoutExpired) as error:
        raise StorageError(f"git {' '.join(args[:3])} failed: {error}") from error


class BranchTransport:
    """Commit objects to a data branch with git plumbing in a throwaway bare repository."""

    IDENTITY = {"GIT_AUTHOR_NAME": "agentctl telemetry", "GIT_AUTHOR_EMAIL": "agentctl@users.noreply.github.com",
                "GIT_COMMITTER_NAME": "agentctl telemetry", "GIT_COMMITTER_EMAIL": "agentctl@users.noreply.github.com"}

    def __init__(self, root: Path, config: Mapping[str, Any], runner: Runner = run_git, attempts: int = 4) -> None:
        self.root, self.remote, self.branch = root, config["remote"], config["branch"]
        self.run, self.attempts = runner, attempts
        self.target = f"branch:{self.remote}/{self.branch}"

    def git(self, repo: Path, *args: str, input: str | None = None, env: Mapping[str, str] | None = None) -> str:
        result = self.run(["-C", str(repo), *args], input=input, env=env)
        if result.returncode != 0:
            detail = " ".join((result.stderr or "").split())[:300]
            raise StorageError(f"git {args[0]} failed for {self.target}: {detail or result.returncode}")
        return result.stdout

    def url(self) -> str:
        return self.git(self.root, "remote", "get-url", self.remote).strip()

    def fetch(self, repo: Path, url: str) -> bool:
        """Fetch the branch tip into `repo`; False when the branch does not exist yet."""
        if self.run(["init", "--quiet", "--bare", str(repo)]).returncode != 0:
            raise StorageError(f"cannot create a scratch repository for {self.target}")
        if not self.git(repo, "ls-remote", "--heads", url, f"refs/heads/{self.branch}").strip():
            return False
        self.git(repo, "fetch", "--quiet", "--depth=1", url, f"+refs/heads/{self.branch}:refs/heads/{self.branch}")
        return True

    def tree(self, repo: Path, prefix: str) -> dict[str, str]:
        listing = self.git(repo, "ls-tree", "-r", "--full-tree", self.branch, "--", prefix)
        entries = {}
        for line in listing.splitlines():
            meta, _, path = line.partition("\t")
            parts = meta.split()
            if len(parts) == 3 and parts[1] == "blob":
                entries[path] = parts[2]
        return entries

    def push(self, cache: Path, prefix: str, keys: list[str]) -> None:
        files = cached_files(cache, prefix, partitions_of(keys, prefix))
        url = self.url()
        for _ in range(self.attempts):
            with tempfile.TemporaryDirectory() as directory:
                repo = Path(directory) / "repo.git"
                exists = self.fetch(repo, url)
                env = {"GIT_INDEX_FILE": str(Path(directory) / "index"), **self.IDENTITY}
                remote = self.tree(repo, prefix) if exists else {}
                if exists:
                    self.git(repo, "read-tree", self.branch, env=env)
                blobs = self.git(repo, "hash-object", "-w", "--stdin-paths",
                                 input="".join(f"{path}\n" for path in files)).split()
                changes = [(blob, path.relative_to(cache).as_posix()) for blob, path in zip(blobs, files)
                           if remote.get(path.relative_to(cache).as_posix()) != blob]
                if not changes:
                    return
                self.git(repo, "update-index", "--add", "--index-info",
                         input="".join(f"100644 {blob}\t{path}\n" for blob, path in changes), env=env)
                tree = self.git(repo, "write-tree", env=env).strip()
                parents = ["-p", self.branch] if exists else []
                commit = self.git(repo, "commit-tree", tree, *parents, "-m", "chore(agents): record telemetry",
                                  env=env).strip()
                pushed = self.run(["-C", str(repo), "push", "--quiet", url, f"{commit}:refs/heads/{self.branch}"])
                if pushed.returncode == 0:
                    return
                detail = " ".join((pushed.stderr or "").split())[:300]
        raise StorageError(f"telemetry upload to {self.target} failed after {self.attempts} attempts: {detail}")

    def pull(self, cache: Path, prefix: str, since: str | None) -> list[str]:
        url = self.url()
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory) / "repo.git"
            if not self.fetch(repo, url):
                return []
            wanted = []
            for path, blob in self.tree(repo, prefix).items():
                relative = path[len(prefix):]
                if (path.startswith(prefix) and BRANCH_PATH.fullmatch(relative)
                        and in_window(relative.split("/", 1)[0], since)):
                    local = cache / path
                    current = local.read_bytes() if local.is_file() else None
                    if current is None or git_blob(current) != blob:
                        wanted.append((path, blob))
            if wanted:
                output = self.run(["-C", str(repo), "cat-file", "--batch"],
                                  input="".join(f"{blob}\n" for _, blob in wanted))
                if output.returncode != 0:
                    raise StorageError(f"git cat-file failed for {self.target}")
                data = output.stdout.encode("utf-8")
                offset = 0
                for path, _ in wanted:
                    header_end = data.index(b"\n", offset)
                    size = int(data[offset:header_end].split()[2])
                    write_atomic(cache / path, data[header_end + 1:header_end + 1 + size])
                    offset = header_end + 1 + size + 1
            return sorted({path[len(prefix):].split("/", 1)[0] for path, _ in wanted})


def git_blob(data: bytes) -> str:
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


class LocalTransport:
    """A directory with the same layout; a no-op when it is the cache itself."""

    def __init__(self, config: Mapping[str, Any]) -> None:
        self.directory = Path(config["directory"])
        self.target = f"local:{self.directory}"

    def copy(self, source: Path, destination: Path, files: list[Path]) -> list[str]:
        if source.resolve() == destination.resolve():
            return []
        copied = []
        for path in files:
            target = destination / path.relative_to(source)
            if not target.is_file() or target.read_bytes() != path.read_bytes():
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, target)
                copied.append(path.relative_to(source).as_posix())
        return copied

    def push(self, cache: Path, prefix: str, keys: list[str]) -> None:
        self.copy(cache, self.directory, [cache / key for key in keys])

    def pull(self, cache: Path, prefix: str, since: str | None) -> list[str]:
        files = [path for path in cached_files(self.directory, prefix)
                 if in_window(path.relative_to(self.directory / prefix).parts[0], since)]
        copied = self.copy(self.directory, cache, files)
        return sorted({key[len(prefix):].split("/", 1)[0] for key in copied})


def transport(config: Mapping[str, Any], root: Path, gcloud: Gcloud | None = None,
              runner: Runner = run_git) -> Transport:
    if config["backend"] == "gcs":
        return GcsTransport(config, gcloud)
    if config["backend"] == "branch":
        return BranchTransport(root, config, runner)
    return LocalTransport(config)


# ------------------------------------------------------------- operations

def collect(records: list[Record], *, cache: Path, config: Mapping[str, Any], redactor: Redactor,
            sink: Transport | None = None, upload: bool = False, dry_run: bool = False) -> dict[str, Any]:
    """Validate, scan, spool, and optionally upload. A dry run writes nothing and calls no transport."""
    prefix = config["prefix"]
    entries = serialize(records, redactor, prefix)
    sources = Counter(json.loads(data)["source"] for data in entries.values())
    result: dict[str, Any] = {"backend": config["backend"], "dry_run": dry_run, "records": len(entries),
                              "sources": dict(sorted(sources.items())), "partitions": partitions_of(entries, prefix)}
    uploaded = load_uploaded(cache)
    target = sink.target if sink else None
    done = uploaded.get(target, {}) if target else {}
    pending = [key for key, data in entries.items() if done.get(key) != digest(data)]
    if dry_run:
        result.update(spooled=0, uploaded=0, pending_upload=len(pending) if upload else 0)
        return result
    result["spooled"] = len(spool(cache, entries))
    result["uploaded"] = 0
    if upload:
        if sink is None:
            raise StorageError("upload needs a transport")
        if pending:
            sink.push(cache, prefix, pending)
            done = dict(done)
            done.update({key: digest(entries[key]) for key in pending})
            uploaded[sink.target] = done
            save_uploaded(cache, uploaded)
        result.update(uploaded=len(pending), skipped=len(entries) - len(pending), target=sink.target)
    return result


def load_cache(cache: Path, prefix: str, redactor: Redactor) -> tuple[list[Record], dict[str, int]]:
    """Valid, secret-free records from the cache (newest per record_id) and rejection counts by reason."""
    latest: dict[str, Record] = {}
    rejected: Counter[str] = Counter()
    for path in cached_files(cache, prefix):
        try:
            lines = path.read_text(encoding="utf-8").splitlines()
        except (OSError, UnicodeDecodeError):
            rejected["unreadable"] += 1
            continue
        for line in lines:
            if not line.strip():
                continue
            try:
                record = json.loads(line)
            except (ValueError, RecursionError):
                rejected["invalid-json"] += 1
                continue
            if reason := check(record, redactor):
                rejected[reason.split(":", 1)[0]] += 1
                continue
            if newer(record, latest.get(record["record_id"])):
                latest[record["record_id"]] = record
    return [latest[key] for key in sorted(latest)], dict(sorted(rejected.items()))


RUN_FIELDS = ("source", "recorded_at", "started_at", "completed_at", "session_id", "thread_id", "parent_thread_id",
              "run_id", "harness", "provider", "model", "effort", "work_type", "review_tier", "status")
USAGE_FIELDS = ("input_tokens", "cached_input_tokens", "cache_write_tokens", "output_tokens", "reasoning_tokens",
                "total_tokens", "cost_usd", "context_peak_ratio", "wall_clock_ms", "active_compute_ms",
                "attempt_count", "compaction_count", "error_count")
DIFF_FIELDS = ("files_changed", "insertions", "deletions")
QUOTA_FIELDS = ("timestamp", "event_type", "provider", "window_id", "window_duration_mins", "used_percent",
                "resets_at", "delta_percent", "wait_ms", "fallback_provider", "fallback_model", "reason")
REF_FIELDS = (("issues", "issue"), ("prs", "pr"), ("commits", "commit"))
TABLES = ("telemetry_quota_events", "telemetry_operations", "telemetry_run_refs", "telemetry_runs")


def project(connection: sqlite3.Connection, records: Iterable[Record]) -> dict[str, int]:
    """Replace the telemetry tables with `records` (already checked by load_cache)."""
    counts = Counter()
    for table in TABLES:
        connection.execute(f"DELETE FROM {table}")
    columns = ("record_id", *RUN_FIELDS, *USAGE_FIELDS, *DIFF_FIELDS, "raw_json")
    insert_run = (f"INSERT INTO telemetry_runs({', '.join(columns)}) "
                  f"VALUES ({', '.join('?' for _ in columns)})")
    insert_quota = (f"INSERT INTO telemetry_quota_events(record_id, {', '.join(QUOTA_FIELDS)}) "
                    f"VALUES ({', '.join('?' for _ in range(len(QUOTA_FIELDS) + 1))})")
    for record in records:
        usage, diff, refs = record.get("usage", {}), record.get("diff_summary", {}), record.get("references", {})
        record_id = record["record_id"]
        connection.execute(insert_run, (record_id, *(record.get(field) for field in RUN_FIELDS),
                                        *(usage.get(field) for field in USAGE_FIELDS),
                                        *(diff.get(field) for field in DIFF_FIELDS), dump(record)))
        values = {(kind, value) for field, kind in REF_FIELDS for value in refs.get(field, [])}
        values.update(("area", value) for value in diff.get("areas", []))
        if "queue_batch" in refs:
            values.add(("queue_batch", refs["queue_batch"]))
        connection.executemany("INSERT INTO telemetry_run_refs(record_id, ref_type, ref_value) VALUES (?, ?, ?)",
                               [(record_id, kind, value) for kind, value in sorted(values)])
        operations: dict[str, list[float]] = {}
        for item in record.get("operations", []):
            total = operations.setdefault(item["operation"], [0, 0, 0])
            total[0] += item["duration_ms"]
            total[1] += item["count"]
            total[2] += item["failure_count"]
        connection.executemany(
            "INSERT INTO telemetry_operations(record_id, operation, duration_ms, count, failure_count) VALUES (?, ?, ?, ?, ?)",
            [(record_id, name, *values) for name, values in sorted(operations.items())])
        events = record.get("quota_events", [])
        connection.executemany(insert_quota, [(record_id, *(event.get(field) for field in QUOTA_FIELDS))
                                              for event in events])
        counts["runs"] += 1
        counts["refs"] += len(values)
        counts["operations"] += len(operations)
        counts["quota_events"] += len(events)
    return {key: counts[key] for key in ("runs", "refs", "operations", "quota_events")}


def sync(*, cache: Path, config: Mapping[str, Any], sink: Transport, since: datetime | None,
         dry_run: bool = False) -> dict[str, Any]:
    """Pull day partitions in range into the cache (a dry run pulls nothing)."""
    bound = since.astimezone(timezone.utc).date().isoformat() if since else None
    result: dict[str, Any] = {"backend": config["backend"], "target": sink.target, "dry_run": dry_run,
                              "since": bound}
    result["partitions"] = [] if dry_run else sink.pull(cache, config["prefix"], bound)
    return result
