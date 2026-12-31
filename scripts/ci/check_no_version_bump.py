#!/usr/bin/env python3
"""Fail a pull request that edits the `version:` line of pubspec.yaml (#1167).

The version bump moved to merge time: a post-merge step on develop
(scripts/github/post_merge.py) applies it once per merged change, so feature PRs
must not touch `version:` themselves (that used to conflict and defeat CI reuse
on every rebase). Usage: check_no_version_bump.py <base-ref> <head-ref>
Exits 1 when the `version:` line differs between the refs.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VERSION_LINE_RE = re.compile(r"^[+-]version:[ \t]*\S+", re.MULTILINE)


def version_line_diff(base: str, head: str) -> str:
    """The `version:` line changes of the pubspec.yaml diff between [base] and [head]."""
    result = subprocess.run(
        ["git", "diff", "--unified=0", f"{base}...{head}", "--", "pubspec.yaml"],
        cwd=ROOT, capture_output=True, text=True,
    )
    if result.returncode != 0:
        print(f"check_no_version_bump: git diff failed: {result.stderr.strip()}", file=sys.stderr)
        return ""
    return "\n".join(
        line for line in result.stdout.splitlines()
        if VERSION_LINE_RE.match(line) and not line.startswith(("+++", "---"))
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", help="base ref (e.g. the PR base SHA)")
    parser.add_argument("head", help="head ref (e.g. HEAD)")
    args = parser.parse_args(argv)
    changed = version_line_diff(args.base, args.head)
    if changed:
        print(
            "check_no_version_bump: this PR edits the `version:` line of pubspec.yaml:\n"
            f"{changed}\n"
            "The version bump happens at merge time on develop (scripts/github/post_merge.py, "
            "#1167); revert the version change and keep the PR version-neutral.",
            file=sys.stderr,
        )
        return 1
    print("check_no_version_bump: pubspec.yaml version line untouched")
    return 0


if __name__ == "__main__":
    sys.exit(main())
