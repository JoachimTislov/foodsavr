#!/usr/bin/env python3
"""Unit tests for scripts/ci/check_no_version_bump.py."""

from __future__ import annotations

import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("check_no_version_bump", ROOT / "scripts/ci/check_no_version_bump.py")
cnvb = importlib.util.module_from_spec(spec)
assert spec.loader is not None
sys.modules["check_no_version_bump"] = cnvb
spec.loader.exec_module(cnvb)

PUBSPEC_V1 = "name: foodsavr\nversion: 1.4.7+12\ndependencies:\n  http: ^1.1.0\n"
PUBSPEC_V2 = "name: foodsavr\nversion: 1.4.8+13\ndependencies:\n  http: ^1.1.0\n"
PUBSPEC_DEP = "name: foodsavr\nversion: 1.4.7+12\ndependencies:\n  http: ^1.2.0\n"


def _git(cwd: Path, *args: str) -> str:
    return subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, check=True).stdout.strip()


class VersionLineDiffTest(unittest.TestCase):
    def _repo(self, root: Path, pubspecs: list[str]) -> list[str]:
        _git(root, "init", "-q", "-b", "develop")
        _git(root, "config", "user.email", "t@t")
        _git(root, "config", "user.name", "t")
        shas = []
        for i, pubspec in enumerate(pubspecs):
            (root / "pubspec.yaml").write_text(pubspec, encoding="utf-8")
            _git(root, "add", ".")
            _git(root, "commit", "-qm", f"c{i}")
            shas.append(_git(root, "rev-parse", "HEAD"))
        return shas

    def test_detects_a_version_line_change(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            base, head = self._repo(root, [PUBSPEC_V1, PUBSPEC_V2])
            with patch.object(cnvb, "ROOT", root):
                changed = cnvb.version_line_diff(base, head)
                self.assertEqual(cnvb.main([base, head]), 1)
        self.assertIn("-version: 1.4.7+12", changed)
        self.assertIn("+version: 1.4.8+13", changed)

    def test_dependency_only_change_is_allowed(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            base, head = self._repo(root, [PUBSPEC_V1, PUBSPEC_DEP])
            with patch.object(cnvb, "ROOT", root):
                changed = cnvb.version_line_diff(base, head)
                self.assertEqual(changed, "")
                self.assertEqual(cnvb.main([base, head]), 0)

    def test_version_bump_fails_main(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            base, head = self._repo(root, [PUBSPEC_V1, PUBSPEC_V2])
            with patch.object(cnvb, "ROOT", root):
                self.assertEqual(cnvb.main([base, head]), 1)

    def test_no_pubspec_change_is_allowed(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            base, head = self._repo(root, [PUBSPEC_V1, PUBSPEC_V1 + "# comment\n"])
            with patch.object(cnvb, "ROOT", root):
                self.assertEqual(cnvb.main([base, head]), 0)

    def test_post_merge_maintenance_branch_allows_version_and_changelog_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (base,) = self._repo(root, [PUBSPEC_V1])
            (root / "assets" / "changelog").mkdir(parents=True)
            (root / "assets" / "changelog" / "en.md").write_text("## 2026-01-01\n\n- Entry.\n", encoding="utf-8")
            (root / "pubspec.yaml").write_text(PUBSPEC_V2, encoding="utf-8")
            _git(root, "add", ".")
            _git(root, "commit", "-qm", "post-merge")
            head = _git(root, "rev-parse", "HEAD")
            with patch.object(cnvb, "ROOT", root):
                self.assertEqual(cnvb.main(["--head-ref", cnvb.POST_MERGE_BRANCH, base, head]), 0)
                self.assertEqual(cnvb.main(["--head-ref", "feat/normal-pr", base, head]), 1)

    def test_post_merge_maintenance_branch_rejects_extra_files_or_dep_edits(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (base,) = self._repo(root, [PUBSPEC_V1])
            (root / "lib").mkdir()
            (root / "lib" / "app.dart").write_text("void main() {}\n", encoding="utf-8")
            (root / "pubspec.yaml").write_text(PUBSPEC_V2, encoding="utf-8")
            _git(root, "add", ".")
            _git(root, "commit", "-qm", "extra-code")
            head = _git(root, "rev-parse", "HEAD")
            with patch.object(cnvb, "ROOT", root):
                self.assertEqual(cnvb.main(["--head-ref", cnvb.POST_MERGE_BRANCH, base, head]), 1)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (base,) = self._repo(root, [PUBSPEC_V1])
            both = PUBSPEC_V2.replace("http: ^1.1.0", "http: ^1.2.0")
            (root / "pubspec.yaml").write_text(both, encoding="utf-8")
            _git(root, "add", ".")
            _git(root, "commit", "-qm", "version-and-dep")
            head = _git(root, "rev-parse", "HEAD")
            with patch.object(cnvb, "ROOT", root):
                self.assertEqual(cnvb.main(["--head-ref", cnvb.POST_MERGE_BRANCH, base, head]), 1)


if __name__ == "__main__":
    unittest.main()
