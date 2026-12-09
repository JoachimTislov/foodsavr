import json
import unittest
from subprocess import CompletedProcess
from unittest.mock import patch

import drain_merge_gate


class DrainMergeGateTests(unittest.TestCase):
    def test_cancels_active_runs_and_waits_for_two_empty_snapshots(self):
        responses = [
            [{"databaseId": 12, "status": "in_progress"}],
            [{"databaseId": 12, "status": "in_progress"}],
            [],
            [],
        ]

        def run(command, **_kwargs):
            if command[1:3] == ["run", "list"]:
                return CompletedProcess(command, 0, json.dumps(responses.pop(0)), "")
            return CompletedProcess(command, 0, "", "")

        with patch.object(drain_merge_gate.subprocess, "run", side_effect=run) as subprocess_run, \
                patch.object(drain_merge_gate.time, "sleep"):
            self.assertEqual(drain_merge_gate.drain("owner/repo", timeout=1, poll=0), [12])
        cancels = [call.args[0] for call in subprocess_run.call_args_list
                   if call.args[0][1:3] == ["run", "cancel"]]
        self.assertEqual(len(cancels), 1)
        self.assertIn("12", cancels[0])

    def test_fails_closed_when_a_run_cannot_be_cancelled(self):
        active = [{"databaseId": 22, "status": "in_progress"}]
        with patch.object(drain_merge_gate, "active_runs", return_value=active), \
                patch.object(drain_merge_gate.subprocess, "run",
                             return_value=CompletedProcess([], 1, "", "permission denied")):
            with self.assertRaisesRegex(RuntimeError, "permission denied"):
                drain_merge_gate.drain("owner/repo", timeout=1, poll=0)

    def test_inactive_runs_are_not_cancelled(self):
        with patch.object(drain_merge_gate, "active_runs", return_value=[]), \
                patch.object(drain_merge_gate.time, "sleep"):
            self.assertEqual(drain_merge_gate.drain("owner/repo", timeout=1, poll=0), [])


if __name__ == "__main__":
    unittest.main()
