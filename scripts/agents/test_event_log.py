#!/usr/bin/env python3
"""Frozen repository history stays readable without the retired writers."""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

import event_log as el


CLI = Path(__file__).with_name("agentctl").resolve()


class FrozenHistoryTest(unittest.TestCase):
    def test_history_is_readable_and_writer_commands_are_gone(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            events = root / ".agents/events/2026/11"
            events.mkdir(parents=True)
            frozen = {
                root / el.LEGACY_SESSIONS_REL: {"session_id": "codex:old", "summary": "Original"},
                root / el.LEGACY_LEDGER_REL: {"session_id": "codex:old", "event": "Earlier rationale"},
                events / "20261123T100000000000Z-codex-old-abcdef.jsonl": {
                    "stream": "sessions", "session_id": "codex:old", "summary": "Updated",
                },
                events / "20261123T100001000000Z-codex-old-abcdef.jsonl": {
                    "stream": "ledger", "session_id": "codex:old", "event": "Later rationale",
                },
            }
            (root / el.LEGACY_SESSIONS_REL).parent.mkdir()
            for path, record in frozen.items():
                path.write_text(json.dumps(record) + "\n", encoding="utf-8")
            original = {path: path.read_bytes() for path in frozen}
            env = {
                **os.environ,
                "AGENT_EVENTS_DIR": str(events.parent),
                "AGENT_SESSION_INDEX": str(root / el.LEGACY_SESSIONS_REL),
                "AGENT_LEDGER_FILE": str(root / el.LEGACY_LEDGER_REL),
                "AGENT_SESSION_ID": "codex:new",
                "AGENTCTL_ONLINE": "0",
            }

            def run(*args: str) -> subprocess.CompletedProcess[str]:
                return subprocess.run([str(CLI), "--database", str(root / "catalog.db"), *args],
                                      cwd=root, env=env, capture_output=True, text=True)

            result = run("trace", "codex:old", "--root", str(root), "--json", "--no-projection")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Deprecated", result.stderr)
            trace = json.loads(result.stdout)
            self.assertEqual(trace["sessions"][0]["summary"], "Updated")
            self.assertEqual([record["event"] for record in trace["ledger"]], ["Earlier rationale", "Later rationale"])
            self.assertEqual(run("log", "event").returncode, 2)
            self.assertEqual(run("sessions", "register", "--status", "completed").returncode, 2)
            self.assertEqual(set(root.rglob("*.jsonl")), set(original))
            self.assertEqual({path: path.read_bytes() for path in frozen}, original)
