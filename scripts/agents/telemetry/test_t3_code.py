"""Synthetic SQLite projections matching the supported T3 Code schema."""
from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory

from . import t3_code
from .test_extractors import SECRET, STAMP
import unittest
from unittest.mock import patch


class T3Tests(unittest.TestCase):
    def test_project_scope_operations_and_child_usage(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            db = root / "state #2.sqlite"
            with closing(sqlite3.connect(db)) as connection, connection:
                connection.executescript("""
                    CREATE TABLE projection_projects(project_id, workspace_root);
                    CREATE TABLE projection_thread_pull_requests(thread_id, repository, number);
                    CREATE TABLE orchestration_v2_projection_threads(
                        thread_id, project_id, default_provider, created_at, updated_at, deleted_at, payload_json);
                    CREATE TABLE orchestration_v2_projection_runs(
                        run_id, thread_id, provider, status, requested_at, completed_at, payload_json);
                    CREATE TABLE orchestration_v2_projection_run_attempts(attempt_id, thread_id, run_id, status);
                    CREATE TABLE orchestration_v2_projection_provider_turns(
                        provider_turn_id, thread_id, provider_thread_id, run_attempt_id, started_at, completed_at, payload_json);
                    CREATE TABLE orchestration_v2_projection_turn_items(
                        turn_item_id, thread_id, type, status, updated_at, payload_json);
                    CREATE TABLE orchestration_v2_projection_subagents(thread_id, run_id, provider_thread_id, child_thread_id);
                    INSERT INTO orchestration_v2_projection_subagents VALUES ('parent','run',NULL,'child');
                    INSERT INTO orchestration_v2_projection_run_attempts VALUES ('attempt','parent','run','succeeded');
                    INSERT INTO orchestration_v2_projection_run_attempts VALUES ('second','parent','run','succeeded');
                """)
                connection.execute("INSERT INTO projection_projects VALUES (?,?)", ("project", str(root)))
                connection.executemany("INSERT INTO orchestration_v2_projection_threads VALUES (?,?,?,?,?,?,?)", [
                    ("parent", "project", "codex", STAMP, STAMP, None, json.dumps({"title": SECRET})),
                    ("child", "elsewhere", "codex", STAMP, STAMP, None, "{}"),
                    ("unrelated", "elsewhere", "codex", STAMP, STAMP, None, "{}"),
                ])
                connection.execute("INSERT INTO orchestration_v2_projection_runs VALUES (?,?,?,?,?,?,?)",
                                   ("run", "parent", "codex", "succeeded", STAMP, "2026-12-03T12:00:04Z",
                                    json.dumps({"startedAt": "2026-12-03T12:00:01Z", "workStartedAt": "2026-12-03T12:00:02Z"})))
                connection.executemany("INSERT INTO orchestration_v2_projection_provider_turns VALUES (?,?,?,?,?,?,?)", [
                    ("1", "parent", "native-parent", "attempt", STAMP, STAMP, json.dumps({
                        "turnTokenUsage": {"inputTokens": 30, "hasSubagents": True},
                        "tokenUsage": {"usedTokens": 50, "maxTokens": 100},
                    })),
                    ("2", "parent", "native-parent", "second", STAMP, STAMP, json.dumps({
                        "turnTokenUsage": {"inputTokens": 11, "hasSubagents": True, "usageScope": "main_agent"},
                    })),
                    ("2b", "parent", "native-parent", "attempt", STAMP, STAMP, json.dumps({
                        "tokenUsage": {"inputTokens": 25, "usedTokens": 60, "maxTokens": 100},
                    })),
                    ("3", "child", "native-child", None, STAMP, STAMP, json.dumps({
                        "tokenUsage": {"inputTokens": 19, "outputTokens": 4, "usedTokens": 23, "maxTokens": 100},
                    })),
                ])
                connection.execute("INSERT INTO orchestration_v2_projection_turn_items VALUES (?,?,?,?,?,?)",
                                   ("item", "parent", "command_execution", "failed", "2026-12-03T12:00:04Z",
                                    json.dumps({"startedAt": "2026-12-03T12:00:02Z",
                                                "title": "python3 -m unittest", "exitCode": 1, "output": SECRET})))
            before = hashlib.sha256(db.read_bytes()).digest()
            with patch.object(sqlite3, "connect", wraps=sqlite3.connect) as connect:
                child, parent = t3_code.extract(root=root, t3_db=db)
            self.assertTrue(connect.call_args.kwargs["uri"])
            self.assertEqual(connect.call_args.args[0], f"{db.as_uri()}?mode=ro")
            self.assertEqual(child["parent_thread_id"], "parent")
            self.assertEqual(child["usage"], {"input_tokens": 19, "output_tokens": 4, "context_peak_ratio": .23})
            self.assertEqual(parent["usage"], {"attempt_count": 2, "input_tokens": 11, "context_peak_ratio": .6})
            self.assertEqual({op["operation"]: (op["duration_ms"], op["failure_count"])
                              for op in parent["operations"]},
                             {"queue_wait": (1000, 0), "workspace_prep": (1000, 0), "local_verify": (2000, 1)})
            self.assertNotIn(SECRET, json.dumps([child, parent]))
            self.assertEqual(hashlib.sha256(db.read_bytes()).digest(), before)
            with closing(sqlite3.connect(db)) as connection, connection:
                connection.execute("ALTER TABLE orchestration_v2_projection_threads DROP COLUMN payload_json")
            self.assertEqual(t3_code.extract(root=root, t3_db=db), [])
