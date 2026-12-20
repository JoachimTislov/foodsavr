#!/usr/bin/env python3
"""Unit tests for healing_dispatch token handling and shared helpers."""

import os
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from scripts.github.healing_dispatch import build_dispatch_command, dispatch_env  # noqa: E402


class DispatchEnvTest(unittest.TestCase):
    def test_no_dispatch_token_returns_none(self) -> None:
        with patch.dict(os.environ, {"GH_TOKEN": "app-token"}, clear=True):
            self.assertIsNone(dispatch_env())

    def test_dispatch_token_overrides_gh_token(self) -> None:
        env_vars = {"GH_TOKEN": "app-token", "GH_DISPATCH_TOKEN": "job-token", "OTHER": "x"}
        with patch.dict(os.environ, env_vars, clear=True):
            env = dispatch_env()
        self.assertIsNotNone(env)
        self.assertEqual(env["GH_TOKEN"], "job-token")
        self.assertEqual(env["OTHER"], "x")


class DispatchHealingTest(unittest.TestCase):
    def test_runner_receives_built_command(self) -> None:
        captured: list[list[str]] = []

        def runner(args: list[str]) -> subprocess.CompletedProcess[str]:
            captured.append(args)
            return subprocess.CompletedProcess(args, 0, "", "")

        from scripts.github.healing_dispatch import dispatch_healing

        dispatch_healing(7, ref="develop", repo="o/r", runner=runner)
        self.assertEqual(captured, [build_dispatch_command(7, ref="develop", repo="o/r")])


if __name__ == "__main__":
    unittest.main()
