"""Read-only, metadata-only telemetry. Each source exposes keyword-only extract()."""
from __future__ import annotations

from collections.abc import Iterable, Iterator
from datetime import datetime, timezone
import json
import math
import os
from pathlib import Path
import re
from typing import Any

if "." in __package__:
    from ..agentctl import (OPERATION_TYPES, QUOTA_EVENT_TYPES, WORKFLOW_USAGE_ALIASES,
                            validate_telemetry_record)
    from ..session_archive import Redactor, env_files, registry_secrets
else:
    from agentctl import (OPERATION_TYPES, QUOTA_EVENT_TYPES, WORKFLOW_USAGE_ALIASES,
                          validate_telemetry_record)
    from session_archive import Redactor, env_files, registry_secrets

Record = dict[str, Any]
ROOT = Path(__file__).resolve().parents[3]
COMMIT = re.compile(r"[0-9a-fA-F]{7,64}")
IDENTIFIER = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:/+\-]{0,127}")


def redactor_for(root: Path) -> Redactor:
    registry = root / "scripts/secrets/registry.toml"
    if not registry.is_file():
        return Redactor()
    return Redactor(registry_secrets(registry, os.environ, env_files(root)))


def obj(value: Any) -> Record:
    return value if isinstance(value, dict) else {}


def array(value: Any) -> list[Any]:
    return value if isinstance(value, list) else []


def decode(value: Any) -> Record:
    try:
        return obj(json.loads(value))
    except (ValueError, TypeError, RecursionError):
        return {}


def jsonl(path: Path) -> Iterator[Record]:
    try:
        with path.open(encoding="utf-8", errors="surrogateescape") as stream:
            for line in stream:
                if row := decode(line):
                    yield row
    except OSError:
        return


def identifier(value: Any) -> str | None:
    return value if isinstance(value, str) and IDENTIFIER.fullmatch(value) else None


def commit(value: Any) -> str | None:
    return value.lower() if isinstance(value, str) and COMMIT.fullmatch(value) else None


def number(value: Any, minimum: float = 0, maximum: float = math.inf) -> int | float | None:
    if type(value) is int or (type(value) is float and math.isfinite(value)):
        if max(minimum, -(2**63)) <= value <= min(maximum, 2**63 - 1):
            return value
    return None


def time(value: Any, *, milliseconds: bool = False) -> datetime | None:
    try:
        if isinstance(value, str):
            value = datetime.fromisoformat(value)
            if value.tzinfo is not None:
                return value.astimezone(timezone.utc)
        elif number(value) is not None:
            if milliseconds:
                value /= 1000
            return datetime.fromtimestamp(value, timezone.utc)
    except (ValueError, OSError, OverflowError):
        pass
    return None


def path_matches(value: Any, root: Path) -> bool:
    try:
        return (isinstance(value, str) and Path(value).is_absolute()
                and Path(value).resolve().is_relative_to(root.resolve()))
    except (OSError, ValueError, RuntimeError):
        return False


def metadata(record: Record, **fields: Any) -> None:
    for key, value in fields.items():
        if text := identifier(value):
            record[key] = text


def observed_metadata(record: Record, seen: dict[str, set[str]], **fields: Any) -> None:
    """Label aggregated counters only when their observed metadata agrees."""
    for key, value in fields.items():
        if text := identifier(value):
            observed = seen.setdefault(key, set())
            observed.add(text)
            if len(observed) == 1:
                record[key] = text
            else:
                record.pop(key, None)


def usage_fields(data: Record, aliases: dict[str, str]) -> Record:
    return {target: amount for source, target in aliases.items()
            if (amount := number(data.get(source))) is not None}


def add_usage(record: Record, usage: Record) -> None:
    if usage:
        totals = record.setdefault("usage", {})
        for key, amount in usage.items():
            totals[key] = totals.get(key, 0) + amount


def operation(record: Record, kind: str, start: datetime | None = None,
              end: datetime | None = None, *, failure: bool = False,
              duration: int | float | None = None) -> None:
    if duration is None:
        duration = max(0, (end - start).total_seconds() * 1000) if start and end else 0
    # Use a map while accumulating a record. finalize() emits the contract array.
    values = record.setdefault("operations", {})
    item = values.setdefault(kind, {"operation": kind, "duration_ms": 0, "count": 0, "failure_count": 0})
    item["duration_ms"] += duration
    item["count"] += 1
    item["failure_count"] += int(failure)


def make_record(source: str, native_id: Any, *, key: str | None = None) -> Record:
    if not (native := identifier(native_id)):
        return {}
    session_id = f"{source}:{native}"
    return {"record_id": f"{session_id}:{key}" if key else session_id, "schema_version": 1,
            "source": source, "harness": source, "session_id": session_id}


def finalize(record: Record, timestamps: Iterable[datetime], since: datetime | None,
             *, redactor: Redactor, started: datetime | None = None, completed: datetime | None = None) -> Record:
    """Use source times and withhold any record that fails validation or secret scanning."""
    times = list(timestamps)
    times.extend(value for value in (started, completed) if value is not None)
    if not record or not times:
        return {}
    latest = max(times)
    if since and latest < (since if since.tzinfo else since.replace(tzinfo=timezone.utc)):
        return {}
    record["recorded_at"] = latest.isoformat()
    if started:
        record["started_at"] = started.isoformat()
    if completed:
        record["completed_at"] = completed.isoformat()
    if isinstance(record.get("operations"), dict):
        record["operations"] = list(record["operations"].values())
    if redactor.scan(json.dumps(record, ensure_ascii=False)) or validate_telemetry_record(record):
        return {}
    return record


# CLI source name -> extractor module.
SOURCES = {"t3": "t3_code", "claude": "claude_code", "codex": "codex",
           "antigravity": "antigravity", "agentctl": "agentctl_runs"}


def extract(*, root: Path = ROOT, home: Path | None = None, since: datetime | None = None,
            t3_db: Path | None = None, include_diff: bool = False,
            sources: Iterable[str] | None = None) -> list[Record]:
    """Collect the selected sources (default: all), filtered by latest recorded activity.

    T3 and native records have separate source identities. A native session run
    through T3 may appear in both sources.
    """
    from importlib import import_module

    from . import git_diff

    selected = list(SOURCES) if sources is None else list(sources)
    if unknown := sorted(set(selected) - set(SOURCES)):
        raise ValueError(f"unknown telemetry source: {', '.join(unknown)}")
    records: list[Record] = []
    for name in selected:
        module = import_module(f".{SOURCES[name]}", __name__)
        options = {"t3_db": t3_db} if name == "t3" else {}
        records.extend(module.extract(root=root, home=home, since=since, **options))
    if include_diff:
        for record in records:
            commits = record.get("references", {}).get("commits", [])
            if commits and (summary := git_diff.summarize(root, commits)):
                record["diff_summary"] = summary
    return records
