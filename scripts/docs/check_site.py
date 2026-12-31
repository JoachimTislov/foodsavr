"""Fail a documentation build when an internal link or asset is missing."""

import re
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[2]

# Every spec and ADR must be listed in the mkdocs.yml nav (ADR 0016), so a new
# file cannot silently drop out of the published portal.
SPEC_GLOBS = ("specs/*.md", "specs/decisions/*.md")
NAV_ENTRY = re.compile(r"^\s*-\s+.*?:\s*(\S+\.md)\s*$")


class References(HTMLParser):
    def __init__(self):
        super().__init__()
        self.urls = []

    def handle_starttag(self, tag, attrs):
        for key, value in attrs:
            if value and ((tag == 'a' and key == 'href') or key == 'src' or (tag == 'link' and key == 'href')):
                self.urls.append(value)


def check(root, prefix="/foodsavr/"):
    errors = []
    pages = list(root.rglob('*.html'))
    for page in pages:
        parser = References()
        parser.feed(page.read_text())
        for reference in parser.urls:
            url = urlsplit(reference)
            if url.scheme or url.netloc or not url.path:
                continue
            path = unquote(url.path)
            if path.startswith('/'):
                if not path.startswith(prefix):
                    errors.append(f'{page.relative_to(root)}: outside site prefix: {reference}')
                    continue
                target = root / path[len(prefix):]
            else:
                target = page.parent / path
            if target.is_dir():
                target /= 'index.html'
            if not target.is_file():
                errors.append(f'{page.relative_to(root)}: missing {reference}')
    if not pages or not (root / 'index.html').is_file():
        errors.append('Site must contain index.html')
    if errors:
        raise SystemExit('\n'.join(errors))
    print(f'Local navigation and assets verified across {len(pages)} HTML pages.')


def nav_pages(mkdocs_yml: Path) -> set[str]:
    """Markdown pages listed in the `nav:` section of a mkdocs.yml file."""
    lines = mkdocs_yml.read_text().splitlines()
    start = next(i for i, line in enumerate(lines) if line.startswith("nav:"))
    pages: set[str] = set()
    for line in lines[start + 1:]:
        if line and not line[0].isspace():
            break  # the nav section ended
        match = NAV_ENTRY.match(line)
        if match:
            pages.add(match.group(1))
    return pages


def check_nav(root: Path) -> None:
    """Fail when a specs/*.md or specs/decisions/*.md file is missing from the nav."""
    listed = nav_pages(root / "mkdocs.yml")
    missing = [
        path.relative_to(root).as_posix()
        for pattern in SPEC_GLOBS
        for path in sorted(root.glob(pattern))
        if path.relative_to(root).as_posix() not in listed
    ]
    if missing:
        raise SystemExit("mkdocs.yml nav is missing spec pages:\n" + "\n".join(missing))
    specs = sum(len(list(root.glob(pattern))) for pattern in SPEC_GLOBS)
    print(f"mkdocs.yml nav lists all {specs} spec and ADR pages.")


if __name__ == '__main__':
    check(Path(sys.argv[1]).resolve())
    check_nav(ROOT)
