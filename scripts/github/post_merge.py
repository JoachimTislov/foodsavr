#!/usr/bin/env python3
"""Post-merge maintenance on develop: compile changelog fragments, bump the version.

Runs from merge-gate.yml on pushes to develop (#1166, #1167). Every merged
user-visible PR leaves changelog fragments in assets/changelog/fragments/; this
step compiles them into assets/changelog/en.md and nb.md under the current day
(UTC) and applies one patch bump to the `version:` line of pubspec.yaml, so the
version advances once per merged user-visible change at merge time instead of
per feature PR. pubspec.lock needs no change: it does not record the root
package's own version. The result is committed and pushed to develop as a
follow-up commit; with nothing to do the step is a no-op, which keeps the
push-triggered run idempotent.

Usage: post_merge.py [--repo owner/name] [--date YYYY-MM-DD] [--apply] [--no-push]
       --apply commits; --no-push commits locally without pushing (default with
       no --apply: dry run, prints the plan only).
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "ci"))
import compile_changelog  # noqa: E402

VERSION_LINE_RE = re.compile(r"^version:[ \t]*(\d+)\.(\d+)\.(\d+)\+(\d+)[ \t]*$", re.MULTILINE)
COMMIT_MESSAGE = "chore(release): compile changelog fragments and bump the version"


@dataclass
class Plan:
    day: str
    compiled: dict[str, list[compile_changelog.Fragment]] = field(default_factory=dict)
    version_old: str | None = None
    version_new: str | None = None

    @property
    def has_work(self) -> bool:
        return any(self.compiled.values()) or self.version_new is not None


def bump_patch(pubspec: str) -> tuple[str, str, str]:
    """One patch bump of the `version:` line, mirroring scripts/version/version_bump.dart.

    Returns (updated text, old version, new version); raises ValueError when the
    line is missing or malformed.
    """
    match = VERSION_LINE_RE.search(pubspec)
    if not match:
        raise ValueError('pubspec.yaml has no "version: MAJOR.MINOR.PATCH+BUILD" line.')
    major, minor, patch, build = (int(match.group(i)) for i in range(1, 5))
    old = f"{major}.{minor}.{patch}+{build}"
    new = f"{major}.{minor}.{patch + 1}+{build + 1}"
    return pubspec.replace(match.group(0), f"version: {new}"), old, new


def plan(root: Path, day: str) -> Plan:
    """What post-merge maintenance would do on the tree at [root]."""
    result = Plan(day=day)
    result.compiled = {
        lang: [f for f in compile_changelog.load_fragments(root / "assets/changelog/fragments") if f.lang == lang]
        for lang in compile_changelog.LANGS
    }
    if any(result.compiled.values()):
        pubspec_path = root / "pubspec.yaml"
        _, old, new = bump_patch(pubspec_path.read_text(encoding="utf-8"))
        result.version_old, result.version_new = old, new
    return result


def apply(root: Path, day: str) -> Plan:
    """Compile the fragments, bump the version, and rewrite the touched files."""
    result = plan(root, day)
    if not result.has_work:
        return result
    compile_changelog.compile_all(root / "assets/changelog", root / "assets/changelog/fragments", day)
    if result.version_new is not None:
        pubspec_path = root / "pubspec.yaml"
        updated, _, _ = bump_patch(pubspec_path.read_text(encoding="utf-8"))
        pubspec_path.write_text(updated, encoding="utf-8")
    return result


def _git(root: Path, *args: str, env: dict[str, str] | None = None) -> str:
    result = subprocess.run(
        ["git", *args], cwd=root, capture_output=True, text=True,
        env={**os.environ, **(env or {})},
    )
    if result.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout.strip()


def commit_and_push(root: Path, repo: str, token: str, result: Plan) -> str:
    """Commit the maintenance changes and push them to develop; returns the SHA."""
    _git(root, "add", "assets/changelog", "pubspec.yaml")
    staged = _git(root, "diff", "--cached", "--name-only", "--", "assets/changelog", "pubspec.yaml")
    if not staged:
        return ""
    detail = f" to {result.version_new}" if result.version_new else ""
    _git(root, "commit", "-m", COMMIT_MESSAGE + detail,
         "-m", "Agent-Session: github-actions:merge-gate")
    sha = _git(root, "rev-parse", "HEAD")
    url = f"https://x-access-token:{token}@github.com/{repo}.git"
    _git(root, "push", url, f"HEAD:develop")
    return sha


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", ""))
    parser.add_argument("--root", default=str(ROOT))
    parser.add_argument("--date", default=None, help="day to compile under (default: today, UTC)")
    parser.add_argument("--apply", action="store_true", help="commit the maintenance changes")
    parser.add_argument("--no-push", action="store_true", help="with --apply: commit locally, do not push")
    args = parser.parse_args(argv)

    day = args.date or datetime.now(timezone.utc).date().isoformat()
    root = Path(args.root)
    if not args.apply:
        result = plan(root, day)
        if not result.has_work:
            print(f"post_merge: nothing to do on {day}")
            return 0
        entries = sum(len(v) for v in result.compiled.values())
        print(f"post_merge: [dry run] would compile {entries} fragment(s) under {day} "
              f"and bump the version {result.version_old} -> {result.version_new}")
        return 0

    result = apply(root, day)
    if not result.has_work:
        print(f"post_merge: nothing to do on {day}")
        return 0
    entries = sum(len(v) for v in result.compiled.values())
    print(f"post_merge: compiled {entries} fragment(s) under {day}; "
          f"version {result.version_old} -> {result.version_new}")
    if args.no_push:
        _git(root, "add", "assets/changelog", "pubspec.yaml")
        _git(root, "commit", "-m", COMMIT_MESSAGE + (f" to {result.version_new}" if result.version_new else ""),
             "-m", "Agent-Session: github-actions:merge-gate")
        print("post_merge: committed locally (--no-push)")
        return 0
    if not args.repo:
        parser.error("--repo or GITHUB_REPOSITORY is required to push")
    token = os.environ.get("GH_TOKEN", "")
    if not token:
        parser.error("GH_TOKEN is required to push")
    sha = commit_and_push(root, args.repo, token, result)
    print(f"post_merge: pushed maintenance commit {sha[:7]} to develop")
    return 0


if __name__ == "__main__":
    sys.exit(main())
