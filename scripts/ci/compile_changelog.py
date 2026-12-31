#!/usr/bin/env python3
"""Compile per-PR changelog fragments into the shared changelog files (#1166).

Feature PRs add `assets/changelog/fragments/<PR number>.<lang>.md` (lang is `en`
or `nb`) holding one or more `- ...` bullet lines, instead of editing
`assets/changelog/en.md` / `nb.md`, so parallel PRs never conflict on the shared
files. A post-merge step on develop (scripts/github/post_merge.py, run by
merge-gate.yml on pushes to develop) calls this script: it inserts the
fragments' bullets at the top of the current day's `## YYYY-MM-DD` section in
each shared changelog (creating the section when the day is new) and deletes the
compiled fragments.

Usage: compile_changelog.py [--date YYYY-MM-DD] [--changelog-dir DIR]
       [--fragments-dir DIR] [--dry-run] [--keep-fragments]
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass
from datetime import date, datetime, timezone
from pathlib import Path

LANGS = ("en", "nb")
FRAGMENT_NAME_RE = re.compile(r"^(\d+)\.(en|nb)\.md$")
HEADING_RE = re.compile(r"^##\s+(\d{4}-\d{2}-\d{2})\s*$")
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


@dataclass
class Fragment:
    pr: int
    lang: str
    path: Path
    bullets: list[str]


def parse_fragment_name(name: str) -> tuple[int, str] | None:
    """`<PR number>.<lang>.md` -> (pr, lang); anything else is not a fragment."""
    match = FRAGMENT_NAME_RE.match(name)
    if not match:
        return None
    return int(match.group(1)), match.group(2)


def load_fragment(path: Path) -> Fragment:
    """Read one fragment file; every non-empty line must be a `- ` bullet."""
    parsed = parse_fragment_name(path.name)
    if parsed is None:
        raise ValueError(f"not a fragment file name: {path.name}")
    pr, lang = parsed
    bullets = [line.rstrip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not bullets:
        raise ValueError(f"{path.name}: fragment has no entries")
    for bullet in bullets:
        if not bullet.startswith("- "):
            raise ValueError(f"{path.name}: not a changelog bullet: {bullet!r}")
    return Fragment(pr=pr, lang=lang, path=path, bullets=bullets)


def load_fragments(fragments_dir: Path) -> list[Fragment]:
    """All fragments in [fragments_dir], ordered by PR number then name."""
    if not fragments_dir.is_dir():
        return []
    fragments = [
        load_fragment(p)
        for p in sorted(fragments_dir.iterdir())
        if p.is_file() and parse_fragment_name(p.name) is not None
    ]
    fragments.sort(key=lambda f: (f.pr, f.lang, f.path.name))
    return fragments


def insert_entries(changelog: str, day: str, bullets: list[str]) -> str:
    """Insert [bullets] at the top of the day's section, keeping the file format.

    A new day gets a `## day` section above the newest existing one; an existing
    day keeps its heading and gains the bullets above its current entries.
    """
    if not bullets:
        return changelog
    lines = changelog.splitlines(keepends=True)
    heading_idx = next(
        (i for i, line in enumerate(lines) if HEADING_RE.match(line.rstrip("\r\n"))), None
    )
    if heading_idx is not None and HEADING_RE.match(lines[heading_idx].rstrip("\r\n")).group(1) == day:
        pos = heading_idx + 1
        if pos < len(lines) and lines[pos].strip() == "":
            pos += 1
        lines[pos:pos] = [f"{bullet}\n" for bullet in bullets]
    else:
        section = [f"## {day}\n", "\n", *[f"{bullet}\n" for bullet in bullets], "\n"]
        lines[heading_idx:heading_idx] = section
    return "".join(lines)


def compile_all(
    changelog_dir: Path,
    fragments_dir: Path,
    day: str,
    apply: bool = True,
    keep_fragments: bool = False,
) -> dict[str, list[Fragment]]:
    """Compile every fragment into `changelog_dir/<lang>.md` for [day].

    Returns the compiled fragments per language. With [apply] the changelogs are
    rewritten and the compiled fragment files deleted (unless [keep_fragments]).
    """
    compiled: dict[str, list[Fragment]] = {lang: [] for lang in LANGS}
    fragments = load_fragments(fragments_dir)
    for lang in LANGS:
        lang_fragments = [f for f in fragments if f.lang == lang]
        if not lang_fragments:
            continue
        changelog_path = changelog_dir / f"{lang}.md"
        text = changelog_path.read_text(encoding="utf-8") if changelog_path.exists() else ""
        bullets = [bullet for fragment in lang_fragments for bullet in fragment.bullets]
        updated = insert_entries(text, day, bullets)
        if apply and updated != text:
            changelog_path.write_text(updated, encoding="utf-8")
        compiled[lang] = lang_fragments
        if apply and not keep_fragments:
            for fragment in lang_fragments:
                fragment.path.unlink()
    return compiled


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--date", default=None, help="day to compile under (default: today, UTC)")
    parser.add_argument("--changelog-dir", default="assets/changelog")
    parser.add_argument("--fragments-dir", default=None, help="default: <changelog-dir>/fragments")
    parser.add_argument("--dry-run", action="store_true", help="print the plan without writing")
    parser.add_argument("--keep-fragments", action="store_true", help="keep fragment files after compiling")
    args = parser.parse_args(argv)

    day = args.date or datetime.now(timezone.utc).date().isoformat()
    if not DATE_RE.match(day):
        parser.error(f"--date must be YYYY-MM-DD, got {day!r}")
    changelog_dir = Path(args.changelog_dir)
    fragments_dir = Path(args.fragments_dir) if args.fragments_dir else changelog_dir / "fragments"

    fragments = load_fragments(fragments_dir)
    if not fragments:
        print(f"compile_changelog: no fragments in {fragments_dir}; nothing to do")
        return 0
    for fragment in fragments:
        print(f"compile_changelog: {fragment.path.name}: {len(fragment.bullets)} entr{'y' if len(fragment.bullets) == 1 else 'ies'}")
    compiled = compile_all(
        changelog_dir, fragments_dir, day,
        apply=not args.dry_run, keep_fragments=args.keep_fragments or args.dry_run,
    )
    if args.dry_run:
        for lang, lang_fragments in compiled.items():
            if lang_fragments:
                print(f"compile_changelog: [dry run] would compile {len(lang_fragments)} fragment(s) into {changelog_dir}/{lang}.md under {day}")
    else:
        for lang, lang_fragments in compiled.items():
            if lang_fragments:
                print(f"compile_changelog: compiled {len(lang_fragments)} fragment(s) into {changelog_dir}/{lang}.md under {day}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
