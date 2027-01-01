#!/usr/bin/env python3
"""Unit tests for scripts/ci/compile_changelog.py."""

from __future__ import annotations

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("compile_changelog", ROOT / "scripts/ci/compile_changelog.py")
cc = importlib.util.module_from_spec(spec)
assert spec.loader is not None
sys.modules["compile_changelog"] = cc
spec.loader.exec_module(cc)

CHANGELOG = """\
## 2026-01-01

- Existing entry one.
- Existing entry two.

## 2025-12-31

- Older entry.
"""


class FragmentParsingTest(unittest.TestCase):
    def test_fragment_names(self):
        self.assertEqual(cc.parse_fragment_name("1166.en.md"), (1166, "en"))
        self.assertEqual(cc.parse_fragment_name("42.nb.md"), (42, "nb"))
        self.assertIsNone(cc.parse_fragment_name("README.md"))
        self.assertIsNone(cc.parse_fragment_name("1166.fr.md"))
        self.assertIsNone(cc.parse_fragment_name("en.md"))
        self.assertIsNone(cc.parse_fragment_name("1166.en.txt"))

    def test_load_fragment_reads_bullets(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "1166.en.md"
            path.write_text("- First entry.\n\n- Second entry.\n", encoding="utf-8")
            fragment = cc.load_fragment(path)
        self.assertEqual(fragment.pr, 1166)
        self.assertEqual(fragment.lang, "en")
        self.assertEqual(fragment.bullets, ["- First entry.", "- Second entry."])

    def test_load_fragment_rejects_non_bullets_and_empty_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            bad = Path(tmp) / "1.en.md"
            bad.write_text("just prose\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                cc.load_fragment(bad)
            empty = Path(tmp) / "2.en.md"
            empty.write_text("\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                cc.load_fragment(empty)
            wrong_name = Path(tmp) / "notes.md"
            wrong_name.write_text("- x\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                cc.load_fragment(wrong_name)

    def test_load_fragments_orders_by_pr_number_and_skips_other_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            fragments_dir = Path(tmp)
            (fragments_dir / "1167.nb.md").write_text("- B.\n", encoding="utf-8")
            (fragments_dir / "1166.en.md").write_text("- A.\n", encoding="utf-8")
            (fragments_dir / "1166.nb.md").write_text("- A nb.\n", encoding="utf-8")
            (fragments_dir / "README.md").write_text("not a fragment\n", encoding="utf-8")
            fragments = cc.load_fragments(fragments_dir)
        self.assertEqual([(f.pr, f.lang) for f in fragments], [(1166, "en"), (1166, "nb"), (1167, "nb")])

    def test_load_fragments_missing_dir_is_empty(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(cc.load_fragments(Path(tmp) / "nope"), [])


class InsertEntriesTest(unittest.TestCase):
    def test_new_day_prepends_a_section(self):
        result = cc.insert_entries(CHANGELOG, "2026-01-02", ["- New entry."])
        self.assertEqual(
            result,
            "## 2026-01-02\n\n- New entry.\n\n" + CHANGELOG,
        )

    def test_existing_day_inserts_above_current_entries(self):
        result = cc.insert_entries(CHANGELOG, "2026-01-01", ["- Fresh entry.", "- Another fresh."])
        self.assertEqual(
            result,
            "## 2026-01-01\n\n- Fresh entry.\n- Another fresh.\n- Existing entry one.\n"
            "- Existing entry two.\n\n## 2025-12-31\n\n- Older entry.\n",
        )

    def test_existing_day_without_blank_line_after_heading(self):
        changelog = "## 2026-01-01\n- Old entry.\n"
        result = cc.insert_entries(changelog, "2026-01-01", ["- New entry."])
        self.assertEqual(result, "## 2026-01-01\n- New entry.\n- Old entry.\n")

    def test_empty_changelog_creates_the_first_section(self):
        self.assertEqual(cc.insert_entries("", "2026-01-02", ["- Only entry."]), "## 2026-01-02\n\n- Only entry.\n\n")

    def test_no_bullets_leaves_text_untouched(self):
        self.assertEqual(cc.insert_entries(CHANGELOG, "2026-01-02", []), CHANGELOG)


class CompileAllTest(unittest.TestCase):
    def _tree(self, root: Path, fragments: dict[str, str], changelogs: dict[str, str]) -> tuple[Path, Path]:
        changelog_dir = root / "assets" / "changelog"
        fragments_dir = changelog_dir / "fragments"
        fragments_dir.mkdir(parents=True)
        for name, text in changelogs.items():
            (changelog_dir / name).write_text(text, encoding="utf-8")
        for name, text in fragments.items():
            (fragments_dir / name).write_text(text, encoding="utf-8")
        return changelog_dir, fragments_dir

    def test_compiles_both_languages_and_deletes_fragments(self):
        with tempfile.TemporaryDirectory() as tmp:
            changelog_dir, fragments_dir = self._tree(
                Path(tmp),
                fragments={"1166.en.md": "- English entry.\n", "1166.nb.md": "- Norsk oppføring.\n",
                           "1167.en.md": "- Second English entry.\n", "1167.nb.md": "- Sekundær norsk.\n"},
                changelogs={"en.md": CHANGELOG, "nb.md": CHANGELOG},
            )
            compiled = cc.compile_all(changelog_dir, fragments_dir, "2026-01-02")
            self.assertEqual([f.pr for f in compiled["en"]], [1166, 1167])
            self.assertEqual([f.pr for f in compiled["nb"]], [1166, 1167])
            en = (changelog_dir / "en.md").read_text(encoding="utf-8")
            nb = (changelog_dir / "nb.md").read_text(encoding="utf-8")
            self.assertTrue(en.startswith("## 2026-01-02\n\n- English entry.\n- Second English entry.\n\n## 2026-01-01"))
            self.assertTrue(nb.startswith("## 2026-01-02\n\n- Norsk oppføring.\n- Sekundær norsk.\n\n## 2026-01-01"))
            self.assertEqual(list(fragments_dir.iterdir()), [])

    def test_compiles_into_an_existing_day(self):
        with tempfile.TemporaryDirectory() as tmp:
            changelog_dir, fragments_dir = self._tree(
                Path(tmp),
                fragments={"1166.en.md": "- New same-day entry.\n"},
                changelogs={"en.md": CHANGELOG, "nb.md": CHANGELOG},
            )
            compiled = cc.compile_all(changelog_dir, fragments_dir, "2026-01-01")
            self.assertEqual([f.pr for f in compiled["en"]], [1166])
            self.assertEqual(compiled["nb"], [])
            en = (changelog_dir / "en.md").read_text(encoding="utf-8")
            self.assertTrue(en.startswith("## 2026-01-01\n\n- New same-day entry.\n- Existing entry one."))
            # nb has no fragment: untouched, and the fragment dir keeps nothing en-related.
            self.assertEqual((changelog_dir / "nb.md").read_text(encoding="utf-8"), CHANGELOG)
            self.assertEqual(list(fragments_dir.iterdir()), [])

    def test_dry_run_writes_nothing_and_keeps_fragments(self):
        with tempfile.TemporaryDirectory() as tmp:
            changelog_dir, fragments_dir = self._tree(
                Path(tmp),
                fragments={"1166.en.md": "- Entry.\n"},
                changelogs={"en.md": CHANGELOG, "nb.md": CHANGELOG},
            )
            compiled = cc.compile_all(changelog_dir, fragments_dir, "2026-01-02", apply=False)
            self.assertEqual([f.pr for f in compiled["en"]], [1166])
            self.assertEqual((changelog_dir / "en.md").read_text(encoding="utf-8"), CHANGELOG)
            self.assertTrue((fragments_dir / "1166.en.md").exists())

    def test_keep_fragments_keeps_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            changelog_dir, fragments_dir = self._tree(
                Path(tmp),
                fragments={"1166.en.md": "- Entry.\n"},
                changelogs={"en.md": CHANGELOG, "nb.md": CHANGELOG},
            )
            cc.compile_all(changelog_dir, fragments_dir, "2026-01-02", keep_fragments=True)
            self.assertTrue((fragments_dir / "1166.en.md").exists())
            self.assertIn("- Entry.", (changelog_dir / "en.md").read_text(encoding="utf-8"))

    def test_no_fragments_is_a_no_op(self):
        with tempfile.TemporaryDirectory() as tmp:
            changelog_dir, fragments_dir = self._tree(Path(tmp), fragments={}, changelogs={"en.md": CHANGELOG})
            compiled = cc.compile_all(changelog_dir, fragments_dir, "2026-01-02")
            self.assertEqual(compiled, {"en": [], "nb": []})
            self.assertEqual((changelog_dir / "en.md").read_text(encoding="utf-8"), CHANGELOG)


class MainTest(unittest.TestCase):
    def test_main_compiles_with_explicit_date(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            changelog_dir, _ = CompileAllTest()._tree(
                root,
                fragments={"1166.en.md": "- Entry.\n"},
                changelogs={"en.md": CHANGELOG, "nb.md": CHANGELOG},
            )
            fragments_dir = changelog_dir / "fragments"
            self.assertEqual(cc.main(["--date", "2026-01-02", "--changelog-dir", str(changelog_dir)]), 0)
            en = (changelog_dir / "en.md").read_text(encoding="utf-8")
            self.assertTrue(en.startswith("## 2026-01-02\n\n- Entry.\n\n"))
            self.assertEqual(list(fragments_dir.iterdir()), [])

    def test_main_rejects_bad_date_and_reports_empty_dir(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with self.assertRaises(SystemExit):
                cc.main(["--date", "Jan 2", "--changelog-dir", str(root)])
            self.assertEqual(cc.main(["--changelog-dir", str(root)]), 0)


class ValidateTest(unittest.TestCase):
    def test_check_accepts_valid_changelogs_and_paired_fragments(self):
        with tempfile.TemporaryDirectory() as tmp:
            changelog_dir, _ = CompileAllTest()._tree(
                Path(tmp),
                fragments={
                    "README.md": "# docs\n",
                    "1166.en.md": "- Added feature.\n",
                    "1166.nb.md": "- La til funksjon.\n",
                },
                changelogs={"en.md": CHANGELOG, "nb.md": CHANGELOG},
            )
            self.assertEqual(cc.main(["--check", "--changelog-dir", str(changelog_dir)]), 0)

    def test_check_rejects_unpaired_or_mismatched_fragments(self):
        with tempfile.TemporaryDirectory() as tmp:
            changelog_dir, _ = CompileAllTest()._tree(
                Path(tmp),
                fragments={"1166.en.md": "- Only English.\n"},
                changelogs={"en.md": CHANGELOG, "nb.md": CHANGELOG},
            )
            self.assertEqual(cc.main(["--check", "--changelog-dir", str(changelog_dir)]), 1)

        with tempfile.TemporaryDirectory() as tmp:
            changelog_dir, _ = CompileAllTest()._tree(
                Path(tmp),
                fragments={
                    "1166.en.md": "- One.\n- Two.\n",
                    "1166.nb.md": "- En.\n",
                },
                changelogs={"en.md": CHANGELOG, "nb.md": CHANGELOG},
            )
            self.assertEqual(cc.main(["--check", "--changelog-dir", str(changelog_dir)]), 1)

        with tempfile.TemporaryDirectory() as tmp:
            changelog_dir, _ = CompileAllTest()._tree(
                Path(tmp),
                fragments={"stray.md": "- Bad name.\n"},
                changelogs={"en.md": CHANGELOG, "nb.md": CHANGELOG},
            )
            self.assertEqual(cc.main(["--check", "--changelog-dir", str(changelog_dir)]), 1)

    def test_check_rejects_mismatched_or_unsorted_changelogs(self):
        with tempfile.TemporaryDirectory() as tmp:
            changelog_dir, _ = CompileAllTest()._tree(
                Path(tmp),
                fragments={},
                changelogs={
                    "en.md": CHANGELOG,
                    "nb.md": "## 2026-01-01\n\n- Only one.\n",
                },
            )
            self.assertEqual(cc.main(["--check", "--changelog-dir", str(changelog_dir)]), 1)

        with tempfile.TemporaryDirectory() as tmp:
            bad_order = "## 2025-12-30\n\n- Older.\n\n## 2026-01-01\n\n- Newer.\n"
            changelog_dir, _ = CompileAllTest()._tree(
                Path(tmp),
                fragments={},
                changelogs={"en.md": bad_order, "nb.md": bad_order},
            )
            self.assertEqual(cc.main(["--check", "--changelog-dir", str(changelog_dir)]), 1)


if __name__ == "__main__":
    unittest.main()
