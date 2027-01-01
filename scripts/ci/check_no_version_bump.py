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
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
POST_MERGE_BRANCH = "chore/post-merge-changelog-version"
VERSION_LINE_RE = re.compile(r"^[+-]version:[ \t]*\S+", re.MULTILINE)
STRICT_VERSION_LINE_RE = re.compile(r"^[+-]version:[ \t]*\d+\.\d+\.\d+\+\d+[ \t]*$")


def _pubspec_diff(base: str, head: str) -> str | None:
    result = subprocess.run(
        ["git", "diff", "--unified=0", f"{base}...{head}", "--", "pubspec.yaml"],
        cwd=ROOT, capture_output=True, text=True,
    )
    if result.returncode != 0:
        print(f"check_no_version_bump: git diff failed: {result.stderr.strip()}", file=sys.stderr)
        return None
    return result.stdout


def version_line_diff(base: str, head: str) -> str:
    """The `version:` line changes of the pubspec.yaml diff between [base] and [head]."""
    diff = _pubspec_diff(base, head)
    if diff is None:
        return ""
    return "\n".join(
        line for line in diff.splitlines()
        if VERSION_LINE_RE.match(line) and not line.startswith(("+++", "---"))
    )


def is_post_merge_maintenance_diff(base: str, head: str, head_ref: str) -> bool:
    """True when [head_ref] is the post-merge maintenance branch and only bumps version + changelogs."""
    if head_ref != POST_MERGE_BRANCH:
        return False
    files_res = subprocess.run(
        ["git", "diff", "--name-only", f"{base}...{head}"],
        cwd=ROOT, capture_output=True, text=True,
    )
    if files_res.returncode != 0:
        return False
    files = [line.strip() for line in files_res.stdout.splitlines() if line.strip()]
    if not files or not all(f == "pubspec.yaml" or f.startswith("assets/changelog/") for f in files):
        return False
    diff = _pubspec_diff(base, head)
    if diff is None:
        return False
    changed = [
        line for line in diff.splitlines()
        if line[:1] in ("+", "-") and not line.startswith(("+++", "---"))
    ]
    return bool(changed) and all(STRICT_VERSION_LINE_RE.match(line) for line in changed)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", help="base ref (e.g. the PR base SHA)")
    parser.add_argument("head", help="head ref (e.g. HEAD)")
    parser.add_argument(
        "--head-ref",
        default=os.environ.get("GITHUB_HEAD_REF", ""),
        help="PR head branch name (allows the post-merge maintenance branch)",
    )
    args = parser.parse_args(argv)
    changed = version_line_diff(args.base, args.head)
    if changed:
        if is_post_merge_maintenance_diff(args.base, args.head, args.head_ref):
            print(f"check_no_version_bump: allowing post-merge maintenance bump on {args.head_ref}")
            return 0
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
