#!/usr/bin/env python3
"""Tests for stdin-blocking chpwd/ls/cd detection (#648)."""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))

import shell_hooks  # noqa: E402


class TestShellHooks(unittest.TestCase):
    def test_probe_rc_files_detects_chpwd_eza_and_cd_alias(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            home = Path(tmpdir)
            (home / ".zshrc").write_text(
                "add-zsh-hook chpwd _ls\n"
                "alias ls='eza -lh'\n"
                "alias cd='cd'\n",
                encoding="utf-8",
            )
            (home / ".bashrc").write_text("export PATH=/usr/bin\n", encoding="utf-8")
            findings = shell_hooks.probe_rc_files(home=home, zdotdir=None)
            kinds = {item["kind"] for item in findings}
            self.assertIn("chpwd", kinds)
            self.assertIn("ls-alias", kinds)
            self.assertIn("cd-alias", kinds)
            report = shell_hooks.probe(home=home, zdotdir=None, live=False)
            self.assertFalse(report["ok"])
            self.assertIn("< /dev/null", report["fix"] or "")
            self.assertIn("git switch", report["fix"] or "")

    def test_clean_rc_files_are_ok(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            home = Path(tmpdir)
            (home / ".zshrc").write_text("export EDITOR=vim\n", encoding="utf-8")
            report = shell_hooks.probe(home=home, zdotdir=None, live=False)
        self.assertTrue(report["ok"])
        self.assertEqual(report["findings"], [])
        self.assertIsNone(report["fix"])

    def test_live_probe_timeout_is_a_hang_finding(self) -> None:
        with patch.object(shell_hooks.subprocess, "run", side_effect=subprocess.TimeoutExpired("zsh", 5)):
            findings = shell_hooks.probe_live_shell(shell="/bin/zsh", env={"PATH": "/usr/bin"})
        self.assertEqual(findings[0]["kind"], "hang")
        self.assertIn("timed out", findings[0]["detail"])
