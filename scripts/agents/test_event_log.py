#!/usr/bin/env python3
"""The bounded audit buffer stays readable; the retired writers stay gone."""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

import event_log as el


CLI = Path(__file__).with_name("agentctl").resolve()


class AuditBufferTest(unittest.TestCase):
    def test_buffer_is_readable_and_writer_commands_are_gone(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            buffer_files = {
                root / el.LEGACY_SESSIONS_REL: {"session_id": "codex:old", "summary": "Original"},
                root / el.LEGACY_LEDGER_REL: {"session_id": "codex:old", "event": "Earlier rationale"},
            }
            (root / el.LEGACY_SESSIONS_REL).parent.mkdir(parents=True)
            for path, record in buffer_files.items():
                path.write_text(json.dumps(record) + "\n", encoding="utf-8")
            original = {path: path.read_bytes() for path in buffer_files}
            env = {
                **os.environ,
                "AGENT_SESSION_INDEX": str(root / el.LEGACY_SESSIONS_REL),
                "AGENT_LEDGER_FILE": str(root / el.LEGACY_LEDGER_REL),
                "AGENT_SESSION_ID": "codex:new",
                "AGENTCTL_ONLINE": "0",
            }

            def run(*args: str) -> subprocess.CompletedProcess[str]:
                return subprocess.run([str(CLI), "--database", str(root / "catalog.db"), *args],
                                      cwd=root, env=env, capture_output=True, text=True)

            result = run("trace", "codex:old", "--root", str(root), "--json")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn("Deprecated", result.stderr)
            trace = json.loads(result.stdout)
            self.assertEqual(trace["sessions"][0]["summary"], "Original")
            self.assertEqual([record["event"] for record in trace["ledger"]], ["Earlier rationale"])
            self.assertEqual(run("log", "event").returncode, 2)
            self.assertEqual(run("sessions", "register", "--status", "completed").returncode, 2)
            self.assertEqual({path: path.read_bytes() for path in buffer_files}, original)
