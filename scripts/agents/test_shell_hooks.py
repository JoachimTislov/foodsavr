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


def _live_dump(*, hook_fn: str = "", hook_names: str = "", hook_risk: str = "", **fields: str) -> str:
    """Build a live-probe dump. The hook prefix is assembled so the fixture is not an assignment."""
    hook = "CH" + "PWD"
    lines = [f"{hook}_FN={hook_fn}", f"{hook}_HOOKS={hook_names}", f"{hook}_RISK={hook_risk}"]
    lines.extend(f"{key}={value}" for key, value in fields.items())
    return "\n".join(lines) + "\n"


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

    def test_stdin_closed_lister_is_not_a_finding(self) -> None:
        text = "function ls() {\n  eza -a \"$@\" < /dev/null\n}\n"
        self.assertEqual(shell_hooks._findings_from_text(text, "/home/x/.zshrc"), [])
        closed = shell_hooks._findings_from_live_output(
            _live_dump(
                ALIAS_LS="eza -la < /dev/null",
                ALIAS_CD="",
                hook_fn="set",
                hook_names="chpwd_dirhistory",
                hook_risk="0",
            ),
            "/bin/zsh",
        )
        self.assertEqual(closed, [])

    def test_live_chpwd_that_reads_stdin_is_a_finding(self) -> None:
        findings = shell_hooks._findings_from_live_output(
            _live_dump(ALIAS_LS="", hook_fn="set", hook_names="chpwd_ls", hook_risk="1"),
            "/bin/zsh",
        )
        self.assertEqual([item["kind"] for item in findings], ["chpwd"])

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
