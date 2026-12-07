"""Synthetic fixtures at the public extractor boundary."""
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

from . import (agentctl_runs, antigravity, claude_code, codex, extract, git_diff,
               validate_telemetry_record)

STAMP = "2026-12-03T12:00:00Z"
SECRET = "sk-ant-testsyntheticsecret"


class ExtractorTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.home = Path(directory.name)
        self.root = self.home / "repo"
        self.root.mkdir()

    def write_lines(self, relative, *rows):
        path = self.home / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("malformed\n" + "".join(json.dumps(row) + "\n" for row in rows),
                        encoding="utf-8")
        return path

    def test_codex_tokens_and_embedded_quota(self):
        def row(kind, **payload):
            return {"type": kind, "timestamp": STAMP, "payload": payload}

        self.write_lines(
            ".codex/sessions/2026/sample.jsonl",
            row("session_meta", session_id="session-1", cwd=str(self.root),
                git={"commit_hash": "a" * 40}, base_instructions=SECRET),
            row("token_usage_record", usage={"input_tokens": 7, "output_tokens": 2}),
            row("event_msg", rate_limits={
                "primary": {"used_percent": 95, "window_minutes": 300, "resets_at": 1796300000},
                "secondary": {"used_percent": 11, "window_minutes": 10080},
            }, stdout=SECRET),
            row("event_msg", rate_limits={
                "primary": {"used_percent": 12, "rate_limit_reached_type": "primary"},
            }),
            row("event_msg", rate_limits={
                "rate_limit_reached_type": "primary",
                "primary": {"used_percent": 40, "window_minutes": 300},
                "secondary": {"used_percent": 10, "window_minutes": 10080},
            }),
            row("event_msg", rate_limits={
                "rate_limit_reached_type": "weekly",
                "primary": {"used_percent": 20, "window_minutes": 300},
                "secondary": {"used_percent": 80, "window_minutes": 10080},
            }),
        )
        record, = codex.extract(root=self.root, home=self.home)
        self.assertEqual(record["usage"]["input_tokens"], 7)
        self.assertEqual(record["references"]["commits"], ["a" * 40])
        self.assertEqual(
            [(event["window_id"], event["event_type"]) for event in record["quota_events"]],
            [
                ("5h", "exhausted"), ("weekly", "snapshot_post"),
                ("5h", "exhausted"),
                ("5h", "exhausted"), ("weekly", "snapshot_post"),
                ("5h", "snapshot_post"), ("weekly", "exhausted"),
            ],
        )
        self.assertNotIn(SECRET, json.dumps(record))

    def test_claude_streamed_usage_and_child_session(self):
        def assistant(tokens):
            return {"type": "assistant", "sessionId": "parent", "timestamp": STAMP,
                    "cwd": str(self.root), "effort": "high", "message": {
                        "id": "msg_1", "model": "claude-sonnet", "usage": {"output_tokens": tokens},
                        "content": [{"type": "text", "text": SECRET}],
                    }}

        self.write_lines(".claude/projects/project/parent.jsonl",
                         assistant(1), assistant(5),
                         {"type": "tools-used", "tools": ["Bash", "Read"]},
                         {"type": "queue-operation", "operation": "enqueue", "timestamp": STAMP})
        self.write_lines(".claude/projects/project/parent/subagents/agent-child.jsonl", assistant(3))
        parent, child = claude_code.extract(root=self.root, home=self.home)
        self.assertEqual(parent["usage"]["output_tokens"], 5)
        self.assertEqual(parent["effort"], "high")
        self.assertEqual(child["parent_thread_id"], "parent")
        self.assertNotEqual(child["session_id"], parent["session_id"])
        self.assertEqual(child["usage"]["output_tokens"], 3)
        self.assertEqual({op["operation"] for op in parent["operations"]},
                         {"model_inference", "command_exec", "context_load", "queue_wait"})
        self.assertNotIn(SECRET, json.dumps([parent, child]))

    def test_antigravity_projects_only_step_metadata(self):
        self.write_lines(
            ".gemini/antigravity-acp/brain/session/.system_generated/logs/transcript.jsonl",
            {"type": "PLANNER_RESPONSE", "created_at": STAMP, "model": "gemini",
             "input_tokens": 50, "output_tokens": 5, "cache_read_tokens": 15, "content": SECRET},
            {"type": "RUN_COMMAND", "created_at": STAMP, "exit_code": -1, "output": SECRET},
            {"type": "VIEW_FILE", "created_at": STAMP, "content": SECRET},
            {"type": ["malformed"], "created_at": "not a date"},
        )
        record, = antigravity.extract(root=self.root, home=self.home)
        self.assertEqual(record["usage"]["cached_input_tokens"], 15)
        self.assertEqual([(op["operation"], op["failure_count"]) for op in record["operations"]],
                         [("model_inference", 0), ("command_exec", 1), ("context_load", 0)])
        self.assertNotIn(SECRET, json.dumps(record))

    def test_agentctl_prefers_result_aggregates_and_preserves_event_quota(self):
        operation = {"operation": "command_exec", "duration_ms": 2, "count": 1,
                     "failure_count": 0, "stderr": SECRET}
        quota = {"event_type": "exhausted", "timestamp": "2026-12-03T12:00:00+00:00", "provider": "codex",
                 "window_id": "5h", "used_percent": 100, "prompt": SECRET}
        malformed = self.root / ".agents/state/runs/run-0/result.json"
        malformed.parent.mkdir(parents=True)
        malformed.write_text(json.dumps({
            "run_id": "run-0", "started_at": STAMP, "provider": "codex",
            "operations": [{"operation": ["bad"], "duration_ms": 1, "count": 1, "failure_count": 0}],
            "quota_events": [{"event_type": {"bad": True}, "timestamp": STAMP, "provider": "codex"}],
        }), encoding="utf-8")
        self.write_lines("repo/.agents/state/runs/run-0/events.jsonl",
                         {"type": "operation", "timestamp": STAMP, "operation": ["bad"]})
        result = self.root / ".agents/state/runs/run-1/result.json"
        result.parent.mkdir(parents=True)
        result.write_text(json.dumps({
            "run_id": "run-1", "started_at": STAMP, "provider": "codex",
            "usage": {"output_tokens": 3, "ignored": SECRET}, "operations": [operation],
            "wall_clock_ms": 10, "active_compute_ms": 5,
            "references": {"issues": ["#449", SECRET], "commits": ["a" * 40]},
        }), encoding="utf-8")
        self.write_lines("repo/.agents/state/runs/run-1/events.jsonl",
                         {"type": "operation", "timestamp": STAMP, **operation},
                         {"type": "quota", **quota})
        bad_record, record = agentctl_runs.extract(root=self.root)
        self.assertEqual(bad_record["run_id"], "run-0")
        self.assertNotIn("operations", bad_record)
        self.assertNotIn("quota_events", bad_record)
        self.assertEqual(record["operations"], [{k: v for k, v in operation.items() if k != "stderr"}])
        self.assertEqual(record["quota_events"], [{k: v for k, v in quota.items() if k != "prompt"}])
        self.assertEqual(record["references"]["issues"], ["#449"])
        self.assertEqual(record["usage"], {"output_tokens": 3, "wall_clock_ms": 10, "active_compute_ms": 5})
        self.assertNotIn(SECRET, json.dumps(record))

    def test_missing_sources_return_empty_and_cutoff_is_inclusive(self):
        self.assertEqual(extract(root=self.root, home=self.home), [])
        self.write_lines(".codex/sessions/session.jsonl", {
            "type": "session_meta", "timestamp": STAMP,
            "payload": {"id": "session", "cwd": str(self.root)},
        })
        cutoff = datetime(2026, 12, 3, 12, tzinfo=timezone.utc)
        record, = extract(root=self.root, home=self.home, since=cutoff)
        self.assertEqual(validate_telemetry_record(record), [])
        self.assertEqual(extract(root=self.root, home=self.home,
                                 since=cutoff + timedelta(seconds=1)), [])

    def test_secret_shaped_identifier_withholds_the_record(self):
        self.write_lines(".codex/sessions/session.jsonl", {
            "type": "session_meta", "timestamp": STAMP,
            "payload": {"id": SECRET, "cwd": str(self.root)},
        })
        self.assertEqual(codex.extract(root=self.root, home=self.home), [])

    def test_git_diff_enrichment_uses_only_coarse_areas_and_deduplicates_refs(self):
        def git(*args):
            return subprocess.check_output(["git", "-C", str(self.root), *args],
                                           text=True, stderr=subprocess.DEVNULL).strip()

        git("init", "--template=")
        (self.root / "lib").mkdir()
        (self.root / "lib" / SECRET).write_text("one\ntwo\n", encoding="utf-8")
        git("add", "lib")
        git("-c", "user.email=fixture@example.com", "-c", "user.name=Fixture",
            "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "commit", "-m", "fixture")
        revision = git("rev-parse", "HEAD")
        expected = {"files_changed": 1, "insertions": 2, "deletions": 0, "areas": ["lib"]}
        self.assertEqual(git_diff.summarize(self.root, [revision, revision[:10], "0" * 40]), expected)
        self.write_lines(".codex/sessions/session.jsonl", {
            "type": "session_meta", "timestamp": STAMP,
            "payload": {"id": "session", "cwd": str(self.root), "git": {"commit_hash": revision}},
        })
        record, = extract(root=self.root, home=self.home, include_diff=True)
        self.assertEqual(record["diff_summary"], expected)
        self.assertEqual(validate_telemetry_record(record), [])
        self.assertNotIn(SECRET, json.dumps(record))

    def test_registered_literal_secret_withholds_the_record(self):
        registry = self.root / "scripts/secrets/registry.toml"
        registry.parent.mkdir(parents=True)
        registry.write_text("[secrets.PRIVATE_CREDENTIAL]\npublic = false\n", encoding="utf-8")
        (self.root / ".env").write_text("PRIVATE_CREDENTIAL=opaqueSyntheticSecret\n", encoding="utf-8")
        self.write_lines(".codex/sessions/session.jsonl", {
            "type": "session_meta", "timestamp": STAMP,
            "payload": {"id": "session", "cwd": str(self.root), "model_provider": "opaqueSyntheticSecret"},
        })
        self.assertEqual(codex.extract(root=self.root, home=self.home), [])

    def test_out_of_range_usage_does_not_break_later_rows(self):
        self.write_lines(
            ".codex/sessions/session.jsonl",
            {"type": "session_meta", "timestamp": STAMP,
             "payload": {"id": "session", "cwd": str(self.root)}},
            {"type": "token_usage_record", "payload": {"usage": {"input_tokens": 10**400}}},
            {"type": "token_usage_record", "payload": {"usage": {"input_tokens": 1.5}}},
        )
        record, = codex.extract(root=self.root, home=self.home)
        self.assertEqual(record["usage"]["input_tokens"], 1.5)
