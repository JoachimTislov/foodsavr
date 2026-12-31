"""Stage the curated Pages sources for the documentation build (ADR 0016).

GitHub Pages is the Project & Spec Portal: the vision page, the contributor
guides, the canonical specs and ADRs, and the brand assets. Historical and
research material (`doc/integrations/`, `doc/plan/`, `doc/research/`, ...)
and the remaining root working files (`INDEX.md`, `coding-standards.md`, the
retired roadmap) stay in the repository; hooks.py rewrites links to them to
GitHub `HEAD`.
"""

import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# The only `doc/` pages published on Pages.
DOC_PAGES = ("humans.md", "local-web.md", "test-strategy.md")


def prepare():
    destination = ROOT / "build/docs-source"
    shutil.rmtree(destination, ignore_errors=True)
    destination.mkdir(parents=True)
    shutil.copytree(ROOT / "assets/logos", destination / "assets/logos")
    specs_source = ROOT / "specs"
    specs_destination = destination / "specs"
    specs_destination.mkdir()
    for item in sorted(specs_source.iterdir()):
        if item.name == "sync-ledger.jsonl":
            continue
        if item.is_dir():
            shutil.copytree(item, specs_destination / item.name)
        else:
            shutil.copy2(item, specs_destination / item.name)
    doc_destination = destination / "doc"
    doc_destination.mkdir()
    for name in DOC_PAGES:
        shutil.copy2(ROOT / "doc" / name, doc_destination / name)
    shutil.copy2(ROOT / "README.md", destination / "project-overview.md")
    shutil.copy2(ROOT / "CONTRIBUTING.md", destination / "CONTRIBUTING.md")
    home = (ROOT / "doc/pages-home.md").read_text()
    (destination / "index.md").write_text(home.replace("](../", "]("))
    styles = destination / "stylesheets"
    styles.mkdir()
    shutil.copy2(ROOT / "scripts/docs/extra.css", styles / "extra.css")


if __name__ == "__main__":
    prepare()
