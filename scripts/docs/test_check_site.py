#!/usr/bin/env python3
"""Tests for the published-site link check and the mkdocs.yml nav completeness check (ADR 0016)."""

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("check_site", ROOT / "scripts/docs/check_site.py")
check_site = importlib.util.module_from_spec(spec)
assert spec.loader is not None
sys.modules["check_site"] = check_site
spec.loader.exec_module(check_site)


def make_repo(root: Path, nav: str, files: dict[str, str]) -> None:
    (root / "mkdocs.yml").write_text("site_name: test\nnav:\n" + nav)
    for rel, text in files.items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)


class NavCompletenessTest(unittest.TestCase):
    def test_nav_entries_collect_markdown_pages(self):
        with tempfile.TemporaryDirectory() as directory:
            mkdocs_yml = Path(directory) / "mkdocs.yml"
            mkdocs_yml.write_text(
                "site_name: test\n"
                "nav:\n"
                "  - The vision: index.md\n"
                "  - Specification:\n"
                "      - Start here: specs/INDEX.md\n"
                "      - CI and publishing: specs/ci-workflows.md\n"
                "  - Project:\n"
                "      - Readme: project-overview.md\n"
                "theme:\n"
                "  name: material\n"
            )
            self.assertEqual(check_site.nav_pages(mkdocs_yml),
                             {"index.md", "specs/INDEX.md", "specs/ci-workflows.md", "project-overview.md"})

    def test_missing_spec_or_adr_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            make_repo(root,
                      "  - Start here: specs/INDEX.md\n  - Architecture: specs/architecture.md\n",
                      {"specs/INDEX.md": "# specs\n", "specs/architecture.md": "# arch\n",
                       "specs/decisions/0016-documentation-publishing-strategy.md": "# adr\n"})
            with self.assertRaises(SystemExit) as caught:
                check_site.check_nav(root)
            self.assertIn("specs/decisions/0016-documentation-publishing-strategy.md", str(caught.exception))

    def test_complete_nav_passes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            make_repo(root,
                      "  - Start here: specs/INDEX.md\n"
                      "  - Decisions:\n"
                      "      - Publishing: specs/decisions/0016-documentation-publishing-strategy.md\n",
                      {"specs/INDEX.md": "# specs\n",
                       "specs/decisions/0016-documentation-publishing-strategy.md": "# adr\n"})
            check_site.check_nav(root)  # must not raise

    def test_repository_nav_lists_every_spec_and_adr(self):
        check_site.check_nav(ROOT)  # must not raise


if __name__ == "__main__":
    unittest.main()
