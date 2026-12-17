"""Unit tests for Repowise ensure helpers used by post-checkout."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path
from unittest import mock

from scripts.setup import repowise_tool as rw


class EnsureHelpersTest(unittest.TestCase):
    def test_healthy_false_without_install(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            self.assertFalse(rw.healthy(Path(td)))

    def test_share_cli_symlinks_from_main(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "wt"
            main = Path(td) / "main"
            root.mkdir()
            main.mkdir()
            tool = main / rw.TOOL_DIR
            (tool / "bin").mkdir(parents=True)
            binary = tool / "bin/repowise"
            binary.write_text("#!/bin/sh\necho 'repowise, version 0.61.0'\n", encoding="utf-8")
            binary.chmod(0o755)
            with mock.patch.object(rw, "main_worktree", return_value=main), mock.patch.object(
                rw, "installed", side_effect=lambda r: (r / rw.TOOL_DIR / "bin/repowise").is_file(),
            ):
                self.assertTrue(rw.share_cli_from_main(root))
            self.assertTrue((root / rw.TOOL_DIR).is_symlink())
            self.assertEqual((root / rw.TOOL_DIR).resolve(), tool.resolve())

    def test_ensure_soft_swallows_errors(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            with mock.patch.object(rw, "healthy", return_value=False), mock.patch.object(
                rw, "share_cli_from_main", return_value=False,
            ), mock.patch.object(rw, "install", side_effect=RuntimeError("boom")):
                rw.ensure(root, soft=True)


if __name__ == "__main__":
    unittest.main()
