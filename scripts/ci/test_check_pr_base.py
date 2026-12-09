"""Preflight branch freshness behavior."""

import io
import unittest
from contextlib import redirect_stderr
from subprocess import CompletedProcess
from unittest.mock import patch

import check_pr_base


class CheckPrBaseTests(unittest.TestCase):
    def test_current_base_passes(self):
        with patch.object(check_pr_base, "git", side_effect=[
            CompletedProcess([], 0, "", ""),
            CompletedProcess([], 0, "", ""),
        ]):
            self.assertEqual(check_pr_base.main(["develop"]), 0)

    def test_behind_base_warns_and_passes_only_when_gate_may_rebase(self):
        results = [
            CompletedProcess([], 0, "", ""),
            CompletedProcess([], 1, "", ""),
            CompletedProcess([], 0, "2\n", ""),
        ]
        warning = io.StringIO()
        with patch.object(check_pr_base, "git", side_effect=results), redirect_stderr(warning):
            self.assertEqual(check_pr_base.main(["--allow-behind", "develop"]), 0)
        self.assertIn("2 commit(s) behind", warning.getvalue())

        results = [
            CompletedProcess([], 0, "", ""),
            CompletedProcess([], 1, "", ""),
            CompletedProcess([], 0, "2\n", ""),
        ]
        with patch.object(check_pr_base, "git", side_effect=results), redirect_stderr(io.StringIO()):
            self.assertEqual(check_pr_base.main(["develop"]), 1)

    def test_base_fetch_error_still_fails_with_allow_behind(self):
        with patch.object(check_pr_base, "git", return_value=CompletedProcess([], 128, "", "network error")):
            self.assertEqual(check_pr_base.main(["--allow-behind", "develop"]), 2)


if __name__ == "__main__":
    unittest.main()
