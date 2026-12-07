"""Storage, sync, and projection at the public storage boundary, with fake transports."""
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
from tempfile import TemporaryDirectory
import unittest

from . import ROOT, storage
from .storage import StorageError, sa

SECRET = "sk-ant-testsyntheticsecret"
PREFIX = "telemetry/v1/"


def record(native="one", **fields):
    base = {"record_id": f"codex:{native}", "schema_version": 1, "source": "codex", "harness": "codex",
            "session_id": f"codex:{native}", "recorded_at": "2026-12-03T12:00:00+00:00",
            "started_at": "2026-12-02T23:00:00+00:00", "provider": "openai", "model": "gpt",
            "usage": {"input_tokens": 10, "total_tokens": 12, "cost_usd": 0.5},
            "references": {"issues": ["#450"], "commits": ["abcdef1"], "queue_batch": "8"},
            "diff_summary": {"files_changed": 2, "insertions": 3, "deletions": 1, "areas": ["agents"]},
            "operations": [{"operation": "command_exec", "duration_ms": 5, "count": 1, "failure_count": 0}],
            "quota_events": [{"timestamp": "2026-12-03T11:00:00+00:00", "event_type": "snapshot_pre",
                              "provider": "openai", "used_percent": 40}]}
    base.update(fields)
    return base


class FakeGcloud(sa.Gcloud):
    """`gcloud storage` against a local directory standing in for the bucket."""

    def __init__(self, bucket: Path):
        super().__init__(executable="gcloud")
        self.bucket, self.calls = bucket, []

    def path(self, value):
        return self.bucket / value.split("/", 3)[3] if value.startswith("gs://") else Path(value)

    def run(self, args, timeout=60):
        self.calls.append(args)
        if args[:1] == ["auth"]:
            return subprocess.CompletedProcess(args, 0, "tester\n", "")
        if args[:2] == ["storage", "ls"]:
            base = self.path(args[2])
            lines = [f"{args[2]}{p.name}/" for p in sorted(base.iterdir())] if base.is_dir() else []
            return subprocess.CompletedProcess(args, 0 if lines else 1, "\n".join(lines),
                                               "" if lines else "matched no objects")
        if args[:2] == ["storage", "rsync"]:
            source, destination = self.path(args[-2]), self.path(args[-1])
            shutil.copytree(source, destination, dirs_exist_ok=True)
            return subprocess.CompletedProcess(args, 0, "", "")
        return subprocess.CompletedProcess(args, 1, "", "unexpected")


class StorageTest(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.tmp = Path(directory.name)
        self.cache = self.tmp / "cache"
        self.redactor = sa.Redactor()
        self.gcs = {"backend": "gcs", "prefix": PREFIX, "bucket": "bucket"}

    def database(self):
        connection = sqlite3.connect(self.tmp / "knowledge.sqlite3")
        self.addCleanup(connection.close)
        connection.executescript((ROOT / ".agents/knowledge/schema.sql").read_text(encoding="utf-8"))
        return connection


class ConfigTests(StorageTest):
    def config_root(self, backend):
        (self.tmp / ".agents/telemetry").mkdir(parents=True)
        tracked = json.loads((ROOT / storage.CONFIG).read_text(encoding="utf-8"))
        (self.tmp / storage.CONFIG).write_text(json.dumps({**tracked, "backend": backend}), encoding="utf-8")
        return self.tmp

    def test_gcs_bucket_prefers_environment_then_local_then_archive(self):
        root = self.config_root("gcs")
        archive = {"bucket": "archive-sessions", "project": "archive"}
        self.assertEqual(storage.load_config(root, archive=archive)["bucket"], "archive-sessions")
        self.assertEqual(storage.load_config(root, local={"bucket": "local"}, archive=archive)["bucket"], "local")
        env = {"AGENT_TELEMETRY_BUCKET": "gs://env/"}
        config = storage.load_config(root, environ=env, local={"bucket": "local"}, archive=archive)
        self.assertEqual((config["bucket"], config["project"]), ("env", "archive"))
        with self.assertRaisesRegex(StorageError, "AGENT_TELEMETRY_BUCKET"):
            storage.load_config(root)

    def test_local_section_selects_backend(self):
        root = self.config_root("branch")
        self.assertEqual(storage.load_config(root)["branch"], "agent-review-history")
        self.assertEqual(storage.load_config(root, local={"backend": "local"})["directory"],
                         (root / ".agents/state/telemetry").resolve())

    def test_since_windows(self):
        now = datetime(2026, 12, 7, tzinfo=timezone.utc)
        self.assertEqual(storage.parse_since("7d", now), datetime(2026, 11, 30, tzinfo=timezone.utc))
        self.assertEqual(storage.parse_since("2026-12-01"), datetime(2026, 12, 1, tzinfo=timezone.utc))
        self.assertIsNone(storage.parse_since("all"))
        with self.assertRaises(StorageError):
            storage.parse_since("soon")


class CollectTests(StorageTest):
    def test_object_key_is_partitioned_by_start_day_and_source(self):
        self.assertEqual(storage.object_key(record(), PREFIX), f"{PREFIX}dt=2026-12-02/codex/codex%3Aone.jsonl")
        long_id = record("x" * 128 + ":" + "y" * 120)
        self.assertLessEqual(len(storage.object_key(long_id, PREFIX).rsplit("/", 1)[1]), 220)

    def test_secret_aborts_whole_batch_without_printing_it(self):
        with self.assertRaises(StorageError) as caught:
            storage.collect([record(), record("two", model=SECRET)], cache=self.cache, config=self.gcs,
                            redactor=self.redactor)
        self.assertIn("anthropic-key", str(caught.exception))
        self.assertNotIn(SECRET, str(caught.exception))
        self.assertFalse(self.cache.exists())

    def test_registry_secret_and_invalid_record_abort(self):
        redactor = sa.Redactor({"API_TOKEN": "registry-value-123"})
        with self.assertRaisesRegex(StorageError, "registry:API_TOKEN"):
            storage.collect([record(model="registry-value-123")], cache=self.cache, config=self.gcs, redactor=redactor)
        with self.assertRaisesRegex(StorageError, "invalid: .*prompt is not supported"):
            storage.collect([record(prompt="text")], cache=self.cache, config=self.gcs, redactor=self.redactor)

    def test_dry_run_reports_counts_without_writes_or_gcloud(self):
        gcloud = FakeGcloud(self.tmp / "bucket")
        sink = storage.GcsTransport(self.gcs, gcloud)
        result = storage.collect([record(), record("two")], cache=self.cache, config=self.gcs,
                                 redactor=self.redactor, sink=sink, upload=True, dry_run=True)
        self.assertEqual((result["records"], result["pending_upload"], result["sources"]), (2, 2, {"codex": 2}))
        self.assertEqual(gcloud.calls, [])
        self.assertFalse(self.cache.exists())

    def test_upload_is_partitioned_and_idempotent(self):
        gcloud = FakeGcloud(self.tmp / "bucket")
        sink = storage.GcsTransport(self.gcs, gcloud)
        options = dict(cache=self.cache, config=self.gcs, redactor=self.redactor, sink=sink, upload=True)
        first = storage.collect([record(), record("two")], **options)
        self.assertEqual((first["uploaded"], first["spooled"]), (2, 2))
        rsync = [call for call in gcloud.calls if call[:2] == ["storage", "rsync"]]
        self.assertEqual(rsync[0][-1], f"gs://bucket/{PREFIX}dt=2026-12-02")
        stored = self.tmp / "bucket" / PREFIX / "dt=2026-12-02/codex/codex%3Aone.jsonl"
        self.assertEqual(json.loads(stored.read_text(encoding="utf-8"))["record_id"], "codex:one")
        self.assertEqual(stored.read_text(encoding="utf-8").count("\n"), 1)
        gcloud.calls.clear()
        second = storage.collect([record(), record("two")], **options)
        self.assertEqual((second["uploaded"], second["skipped"]), (0, 2))
        self.assertEqual(gcloud.calls, [])
        third = storage.collect([record(recorded_at="2026-12-04T00:00:00+00:00")], **options)
        self.assertEqual(third["uploaded"], 1)


class SyncTests(StorageTest):
    def test_sync_pulls_partitions_in_range_and_projects(self):
        bucket = self.tmp / "bucket"
        old = record("old", started_at="2026-11-01T00:00:00+00:00", recorded_at="2026-11-01T01:00:00+00:00")
        for item in (record(), old):
            path = bucket / storage.object_key(item, PREFIX)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(storage.dump(item) + "\n", encoding="utf-8")
        gcloud = FakeGcloud(bucket)
        result = storage.sync(cache=self.cache, config=self.gcs, sink=storage.GcsTransport(self.gcs, gcloud),
                              since=datetime(2026, 12, 1, tzinfo=timezone.utc))
        self.assertEqual(result["partitions"], ["dt=2026-12-02"])
        records, rejected = storage.load_cache(self.cache, PREFIX, self.redactor)
        self.assertEqual(([r["record_id"] for r in records], rejected), (["codex:one"], {}))
        connection = self.database()
        counts = storage.project(connection, records)
        self.assertEqual(counts, {"runs": 1, "refs": 4, "operations": 1, "quota_events": 1})
        row = connection.execute("SELECT provider, total_tokens, cost_usd, files_changed FROM telemetry_runs").fetchone()
        self.assertEqual(row, ("openai", 12, 0.5, 2))
        refs = connection.execute("SELECT ref_type, ref_value FROM telemetry_run_refs ORDER BY 1").fetchall()
        self.assertEqual(refs, [("area", "agents"), ("commit", "abcdef1"), ("issue", "#450"), ("queue_batch", "8")])
        self.assertEqual(connection.execute("SELECT event_type, used_percent FROM telemetry_quota_events").fetchone(),
                         ("snapshot_pre", 40))

    def test_dry_run_sync_pulls_nothing(self):
        gcloud = FakeGcloud(self.tmp / "bucket")
        result = storage.sync(cache=self.cache, config=self.gcs, sink=storage.GcsTransport(self.gcs, gcloud),
                              since=None, dry_run=True)
        self.assertEqual((result["partitions"], gcloud.calls), ([], []))

    def test_cache_rejects_secrets_and_keeps_newest_snapshot(self):
        newer = record(recorded_at="2026-12-05T00:00:00+00:00")
        entries = {
            f"{PREFIX}dt=2026-12-02/codex/a.jsonl": storage.dump(record()) + "\n",
            f"{PREFIX}dt=2026-12-03/codex/b.jsonl": storage.dump(newer) + "\n",
            f"{PREFIX}dt=2026-12-03/codex/c.jsonl": storage.dump(record("s", model=SECRET)) + "\n",
            f"{PREFIX}dt=2026-12-03/codex/d.jsonl": "not json\n",
        }
        for key, text in entries.items():
            (self.cache / key).parent.mkdir(parents=True, exist_ok=True)
            (self.cache / key).write_text(text, encoding="utf-8")
        records, rejected = storage.load_cache(self.cache, PREFIX, self.redactor)
        self.assertEqual([r["recorded_at"] for r in records], ["2026-12-05T00:00:00+00:00"])
        self.assertEqual(rejected, {"invalid-json": 1, "secret rules matched": 1})
        connection = self.database()
        storage.project(connection, records)
        storage.project(connection, records)
        self.assertEqual(connection.execute("SELECT COUNT(*) FROM telemetry_quota_events").fetchone(), (1,))


class TransportTests(StorageTest):
    def git(self, *args, cwd=None):
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        return subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True, env=env).stdout

    def test_branch_roundtrip_is_idempotent(self):
        remote = self.tmp / "remote.git"
        self.git("init", "--quiet", "--bare", str(remote))
        clone = self.tmp / "clone"
        self.git("init", "--quiet", str(clone))
        self.git("remote", "add", "origin", str(remote), cwd=clone)
        config = {"backend": "branch", "prefix": PREFIX, "remote": "origin", "branch": "data"}
        sink = storage.BranchTransport(clone, config)
        options = dict(cache=self.cache, config=config, redactor=self.redactor, sink=sink, upload=True)
        storage.collect([record(), record("two")], **options)
        files = self.git("--git-dir", str(remote), "ls-tree", "-r", "--name-only", "data").split()
        self.assertEqual(files, [f"{PREFIX}dt=2026-12-02/codex/codex%3Aone.jsonl",
                                 f"{PREFIX}dt=2026-12-02/codex/codex%3Atwo.jsonl"])
        head = self.git("--git-dir", str(remote), "rev-parse", "data")
        (self.cache / storage.UPLOADED).unlink()  # lose the local manifest: the branch tree still dedupes
        storage.collect([record(), record("two")], **options)
        self.assertEqual(self.git("--git-dir", str(remote), "rev-parse", "data"), head)
        storage.collect([record(recorded_at="2026-12-04T00:00:00+00:00")], **options)
        self.assertEqual(self.git("--git-dir", str(remote), "rev-list", "--count", "data").strip(), "2")
        other = self.tmp / "other"
        result = storage.sync(cache=other, config=config, sink=sink, since=None)
        self.assertEqual(result["partitions"], ["dt=2026-12-02"])
        self.assertEqual(sorted(p.name for p in other.rglob("*.jsonl")), ["codex%3Aone.jsonl", "codex%3Atwo.jsonl"])
        self.assertEqual(storage.sync(cache=other, config=config, sink=sink, since=None)["partitions"], [])

    def test_branch_pull_without_branch_is_empty(self):
        remote = self.tmp / "remote.git"
        self.git("init", "--quiet", "--bare", str(remote))
        self.git("init", "--quiet", str(self.tmp / "clone"))
        self.git("remote", "add", "origin", str(remote), cwd=self.tmp / "clone")
        config = {"backend": "branch", "prefix": PREFIX, "remote": "origin", "branch": "data"}
        result = storage.sync(cache=self.cache, config=config,
                              sink=storage.BranchTransport(self.tmp / "clone", config), since=None)
        self.assertEqual(result["partitions"], [])

    def test_local_directory_copies_both_ways(self):
        config = {"backend": "local", "prefix": PREFIX, "directory": self.tmp / "shared"}
        sink = storage.transport(config, self.tmp)
        storage.collect([record()], cache=self.cache, config=config, redactor=self.redactor, sink=sink, upload=True)
        self.assertTrue((self.tmp / "shared" / storage.object_key(record(), PREFIX)).is_file())
        result = storage.sync(cache=self.tmp / "fresh", config=config, sink=sink, since=None)
        self.assertEqual(result["partitions"], ["dt=2026-12-02"])


if __name__ == "__main__":
    unittest.main()
