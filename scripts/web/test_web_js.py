#!/usr/bin/env python3
"""The web JavaScript check fails on a real defect under web/** (#964)."""

from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECK = ROOT / "scripts" / "ci" / "check_web_js.py"
WEB = ROOT / "web"


def run_check(*args: str, cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(CHECK), *args],
        cwd=cwd or ROOT,
        text=True,
        capture_output=True,
        check=False,
    )


class WebJavaScriptCheckTest(unittest.TestCase):
    def test_current_web_javascript_passes(self) -> None:
        result = run_check()
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)

    def test_syntax_error_in_a_web_script_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tree = Path(tmp)
            shutil.copytree(WEB, tree / "web")
            broken = tree / "web" / "sw.js"
            broken.write_text(broken.read_text(encoding="utf-8") + "\nfunction (\n", encoding="utf-8")
            result = run_check("--root", str(tree))
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn("sw.js", result.stderr + result.stdout)

    def test_missing_service_worker_placeholder_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tree = Path(tmp)
            shutil.copytree(WEB, tree / "web")
            worker = tree / "web" / "sw.js"
            worker.write_text(
                worker.read_text(encoding="utf-8").replace("__BUILD_ID__", "constant"),
                encoding="utf-8",
            )
            result = run_check("--root", str(tree))
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn("__BUILD_ID__", result.stderr + result.stdout)


if __name__ == "__main__":
    unittest.main()
