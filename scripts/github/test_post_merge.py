#!/usr/bin/env python3
"""Unit tests for scripts/github/post_merge.py."""

from __future__ import annotations

import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("post_merge", ROOT / "scripts/github/post_merge.py")
pm = importlib.util.module_from_spec(spec)
assert spec.loader is not None
sys.modules["post_merge"] = pm
spec.loader.exec_module(pm)

PUBSPEC = "name: foodsavr\nversion: 1.4.7+12\ndependencies:\n  flutter:\n    sdk: flutter\n"
CHANGELOG = "## 2026-01-01\n\n- Existing entry.\n"


def _tree(root: Path, fragments: dict[str, str] | None = None, pubspec: str = PUBSPEC) -> Path:
    changelog_dir = root / "assets" / "changelog"
    fragments_dir = changelog_dir / "fragments"
    fragments_dir.mkdir(parents=True)
    (changelog_dir / "en.md").write_text(CHANGELOG, encoding="utf-8")
    (changelog_dir / "nb.md").write_text(CHANGELOG, encoding="utf-8")
    for name, text in (fragments or {}).items():
        (fragments_dir / name).write_text(text, encoding="utf-8")
    (root / "pubspec.yaml").write_text(pubspec, encoding="utf-8")
    return root


class BumpPatchTest(unittest.TestCase):
    def test_patch_bump_increments_patch_and_build(self):
        updated, old, new = pm.bump_patch(PUBSPEC)
        self.assertEqual((old, new), ("1.4.7+12", "1.4.8+13"))
        self.assertEqual(updated, PUBSPEC.replace("version: 1.4.7+12", "version: 1.4.8+13"))

    def test_rejects_missing_version_line(self):
        with self.assertRaises(ValueError):
            pm.bump_patch("name: foodsavr\n")
        with self.assertRaises(ValueError):
            pm.bump_patch("version: 1.4.7\n")


class PlanTest(unittest.TestCase):
    def test_no_fragments_means_no_work_and_no_bump(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = pm.plan(_tree(Path(tmp)), "2026-01-02")
        self.assertFalse(result.has_work)
        self.assertIsNone(result.version_new)
        self.assertEqual(result.compiled, {"en": [], "nb": []})

    def test_fragments_trigger_a_patch_bump(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = pm.plan(_tree(Path(tmp), {"1166.en.md": "- Entry.\n", "1166.nb.md": "- Oppføring.\n"}), "2026-01-02")
        self.assertTrue(result.has_work)
        self.assertEqual([f.pr for f in result.compiled["en"]], [1166])
        self.assertEqual([f.pr for f in result.compiled["nb"]], [1166])
        self.assertEqual((result.version_old, result.version_new), ("1.4.7+12", "1.4.8+13"))


class ApplyTest(unittest.TestCase):
    def test_apply_compiles_changelogs_bumps_version_and_removes_fragments(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _tree(Path(tmp), {"1166.en.md": "- New entry.\n", "1166.nb.md": "- Ny oppføring.\n"})
            result = pm.apply(root, "2026-01-02")
            self.assertTrue(result.has_work)
            en = (root / "assets/changelog/en.md").read_text(encoding="utf-8")
            nb = (root / "assets/changelog/nb.md").read_text(encoding="utf-8")
            self.assertEqual(en, "## 2026-01-02\n\n- New entry.\n\n" + CHANGELOG)
            self.assertEqual(nb, "## 2026-01-02\n\n- Ny oppføring.\n\n" + CHANGELOG)
            self.assertIn("version: 1.4.8+13", (root / "pubspec.yaml").read_text(encoding="utf-8"))
            self.assertEqual(list((root / "assets/changelog/fragments").iterdir()), [])

    def test_apply_without_fragments_changes_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _tree(Path(tmp))
            result = pm.apply(root, "2026-01-02")
            self.assertFalse(result.has_work)
            self.assertEqual((root / "assets/changelog/en.md").read_text(encoding="utf-8"), CHANGELOG)
            self.assertEqual((root / "pubspec.yaml").read_text(encoding="utf-8"), PUBSPEC)

    def test_apply_is_idempotent_across_runs(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _tree(Path(tmp), {"1166.en.md": "- New entry.\n"})
            pm.apply(root, "2026-01-02")
            again = pm.apply(root, "2026-01-02")
            self.assertFalse(again.has_work)
            en = (root / "assets/changelog/en.md").read_text(encoding="utf-8")
            self.assertEqual(en.count("- New entry."), 1)


class MainTest(unittest.TestCase):
    def test_dry_run_reports_without_touching_the_tree(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _tree(Path(tmp), {"1166.en.md": "- New entry.\n"})
            self.assertEqual(pm.main(["--root", str(root), "--date", "2026-01-02"]), 0)
            self.assertEqual((root / "assets/changelog/en.md").read_text(encoding="utf-8"), CHANGELOG)
            self.assertIn("version: 1.4.7+12", (root / "pubspec.yaml").read_text(encoding="utf-8"))
            self.assertTrue((root / "assets/changelog/fragments/1166.en.md").exists())

    def test_apply_no_push_commits_locally(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _tree(Path(tmp), {"1166.en.md": "- New entry.\n"})
            subprocess.run(["git", "init", "-q", "-b", "develop", str(root)], check=True,
                           stdout=subprocess.DEVNULL)
            for argv in (["git", "config", "user.email", "t@t"], ["git", "config", "user.name", "t"]):
                subprocess.run(argv, cwd=root, check=True)
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            subprocess.run(["git", "commit", "-qm", "base"], cwd=root, check=True)
            self.assertEqual(pm.main(["--root", str(root), "--date", "2026-01-02", "--apply", "--no-push"]), 0)
            log = subprocess.run(["git", "log", "--format=%s%n%b", "-1"], cwd=root, check=True,
                                 text=True, capture_output=True).stdout
            self.assertIn("chore(release): compile changelog fragments and bump the version to 1.4.8+13", log)
            self.assertIn("Agent-Session: github-actions:merge-gate", log)
            status = subprocess.run(["git", "status", "--porcelain"], cwd=root, check=True,
                                    text=True, capture_output=True).stdout
            self.assertEqual(status, "")
            # A second run has nothing left to do.
            self.assertEqual(pm.main(["--root", str(root), "--date", "2026-01-02", "--apply", "--no-push"]), 0)
            count = subprocess.run(["git", "rev-list", "--count", "HEAD"], cwd=root, check=True,
                                   text=True, capture_output=True).stdout.strip()
            self.assertEqual(count, "2")


class SyncMaintenancePrTest(unittest.TestCase):
    def _init_with_remote(self, tmp: Path, fragments: dict[str, str]) -> tuple[Path, Path]:
        origin = tmp / "origin.git"
        work = tmp / "work"
        origin.mkdir()
        work.mkdir()
        subprocess.run(["git", "init", "-q", "--bare", str(origin)], check=True)
        _tree(work, fragments)
        subprocess.run(["git", "init", "-q", "-b", "develop", str(work)], check=True)
        for argv in (["git", "config", "user.email", "t@t"], ["git", "config", "user.name", "t"]):
            subprocess.run(argv, cwd=work, check=True)
        subprocess.run(["git", "add", "."], cwd=work, check=True)
        subprocess.run(["git", "commit", "-qm", "base"], cwd=work, check=True)
        subprocess.run(["git", "remote", "add", "origin", str(origin)], cwd=work, check=True)
        subprocess.run(["git", "push", "-q", "origin", "develop"], cwd=work, check=True)
        return origin, work

    def test_creates_noops_and_updates_rolling_pr(self):
        from unittest.mock import patch

        with tempfile.TemporaryDirectory() as tmp:
            origin, work = self._init_with_remote(
                Path(tmp),
                {"1166.en.md": "- Entry one.\n", "1166.nb.md": "- Oppføring en.\n"},
            )
            gh_calls: list[tuple[str, ...]] = []
            open_pr: list[dict[str, int]] = []

            def fake_gh(root, *args, token):
                gh_calls.append(args)
                if args[:2] == ("pr", "list"):
                    import json
                    return json.dumps(open_pr)
                if args[:2] == ("pr", "create"):
                    open_pr.append({"number": 42})
                    return "https://github.com/owner/repo/pull/42"
                if args[:2] == ("pr", "edit"):
                    return "https://github.com/owner/repo/pull/42"
                raise AssertionError(f"unexpected gh call: {args}")

            with patch.object(pm, "_gh", side_effect=fake_gh):
                plan1, sha1, pr1, changed1 = pm.sync_maintenance_pr(
                    work, "owner/repo", "tok", "2026-01-02", remote_url=str(origin),
                )
                self.assertTrue(plan1.has_work)
                self.assertTrue(changed1)
                self.assertEqual(pr1, 42)
                self.assertEqual(plan1.version_new, "1.4.8+13")
                self.assertTrue(any(c[:2] == ("pr", "create") for c in gh_calls))

                # Second run on unchanged develop: idempotent no-op, no pr edit/create.
                gh_calls.clear()
                _, sha2, pr2, changed2 = pm.sync_maintenance_pr(
                    work, "owner/repo", "tok", "2026-01-02", remote_url=str(origin),
                )
                self.assertFalse(changed2)
                self.assertEqual((sha2, pr2), (sha1, 42))
                self.assertEqual([c[:2] for c in gh_calls], [("pr", "list")])

                # Another PR merges with new fragments -> updates existing PR #42.
                (work / "assets/changelog/fragments/1167.en.md").write_text("- Entry two.\n", encoding="utf-8")
                (work / "assets/changelog/fragments/1167.nb.md").write_text("- Oppføring to.\n", encoding="utf-8")
                subprocess.run(["git", "add", "."], cwd=work, check=True)
                subprocess.run(["git", "commit", "-qm", "second pr"], cwd=work, check=True)
                subprocess.run(["git", "push", "-q", "origin", "develop"], cwd=work, check=True)

                gh_calls.clear()
                plan3, sha3, pr3, changed3 = pm.sync_maintenance_pr(
                    work, "owner/repo", "tok", "2026-01-02", remote_url=str(origin),
                )
                self.assertTrue(changed3)
                self.assertNotEqual(sha3, sha1)
                self.assertEqual(pr3, 42)
                self.assertTrue(any(c[:2] == ("pr", "edit") for c in gh_calls))
                # Main checkout remains clean on develop.
                status = subprocess.run(["git", "status", "--porcelain"], cwd=work, check=True,
                                        text=True, capture_output=True).stdout
                self.assertEqual(status, "")


if __name__ == "__main__":
    unittest.main()
