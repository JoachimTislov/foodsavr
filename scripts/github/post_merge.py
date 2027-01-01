#!/usr/bin/env python3
"""Post-merge maintenance on develop: compile changelog fragments, bump the version.

Runs from merge-gate.yml on pushes to develop (#1166, #1167). Every merged
user-visible PR leaves changelog fragments in assets/changelog/fragments/; this
step compiles them into assets/changelog/en.md and nb.md under the current day
(UTC) and applies one patch bump to the `version:` line of pubspec.yaml, so the
version advances once per merged user-visible change at merge time instead of
per feature PR. pubspec.lock needs no change: it does not record the root
package's own version.

Because `develop` enforces pull requests and green CI with zero bypass actors,
this step publishes the result as a single-commit rolling maintenance branch
(`chore/post-merge-changelog-version`) targeting `develop` and opens or updates
one ready PR for the merge gate to rebase-merge cleanly. With no fragments left
on `develop` the step is a no-op, which keeps push-triggered runs idempotent.

Usage: post_merge.py [--repo owner/name] [--date YYYY-MM-DD] [--apply] [--no-push]
       --apply commits; --no-push commits locally without pushing (default with
       no --apply: dry run, prints the plan only).
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "ci"))
import compile_changelog  # noqa: E402

VERSION_LINE_RE = re.compile(r"^version:[ \t]*(\d+)\.(\d+)\.(\d+)\+(\d+)[ \t]*$", re.MULTILINE)
COMMIT_MESSAGE = "chore(release): compile changelog fragments and bump the version"
MAINTENANCE_BRANCH = "chore/post-merge-changelog-version"
BASE_BRANCH = "develop"
COMMIT_AUTHOR_NAME = "foodsavr-release-gate[bot]"
COMMIT_AUTHOR_EMAIL = "foodsavr-release-gate[bot]@users.noreply.github.com"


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


def _git(root: Path, *args: str, env: dict[str, str] | None = None, check: bool = True) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        ["git", *args], cwd=root, capture_output=True, text=True,
        env={**os.environ, **(env or {})},
    )
    if check and result.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result


def _gh(root: Path, *args: str, token: str) -> str:
    result = subprocess.run(
        ["gh", *args], cwd=root, capture_output=True, text=True,
        env={**os.environ, "GH_TOKEN": token},
    )
    if result.returncode != 0:
        raise RuntimeError(f"gh {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout.strip()


def commit_title(result: Plan) -> str:
    detail = f" to {result.version_new}" if result.version_new else ""
    return COMMIT_MESSAGE + detail


def pr_body(result: Plan) -> str:
    entries = sum(len(v) for v in result.compiled.values())
    prs = sorted({f.pr for frags in result.compiled.values() for f in frags})
    pr_list = ", ".join(f"#{n}" for n in prs) if prs else "none"
    version_line = (
        f"- Version bump: `{result.version_old}` -> `{result.version_new}`\n"
        if result.version_new
        else ""
    )
    return (
        "## Summary\n"
        "Automated post-merge maintenance (#1166, #1167): compiles pending changelog fragments "
        f"into `assets/changelog/en.md` and `assets/changelog/nb.md` under `{result.day}` "
        "and applies one merge-time patch bump to `pubspec.yaml`.\n\n"
        f"- Compiled {entries} fragment file(s) from PR(s): {pr_list}\n"
        f"{version_line}\n"
        "**Door:** two-way\n"
        "**Blast Radius:** low\n"
        "**Model-Used:** none (automation)\n"
    )


def _commit_staged(root: Path, result: Plan) -> str:
    _git(root, "add", "assets/changelog", "pubspec.yaml")
    staged = _git(root, "diff", "--cached", "--name-only", "--", "assets/changelog", "pubspec.yaml").stdout.strip()
    if not staged:
        return ""
    _git(
        root,
        "-c", f"user.name={COMMIT_AUTHOR_NAME}",
        "-c", f"user.email={COMMIT_AUTHOR_EMAIL}",
        "commit",
        "-m", commit_title(result),
        "-m", "Agent-Session: github-actions:merge-gate",
    )
    return _git(root, "rev-parse", "HEAD").stdout.strip()


def _find_open_maintenance_pr(root: Path, repo: str, token: str, branch: str, base: str) -> int | None:
    raw = _gh(
        root,
        "pr", "list",
        "--repo", repo,
        "--head", branch,
        "--base", base,
        "--state", "open",
        "--json", "number",
        token=token,
    )
    items = json.loads(raw or "[]")
    return int(items[0]["number"]) if items else None


def sync_maintenance_pr(
    root: Path,
    repo: str,
    token: str,
    day: str,
    base: str = BASE_BRANCH,
    branch: str = MAINTENANCE_BRANCH,
    remote_url: str | None = None,
) -> tuple[Plan, str, int | None, bool]:
    """Compile pending fragments on latest [base] into a single-commit rolling PR.

    Returns (plan_result, commit_sha, pr_number, changed). Operates in a
    temporary detached worktree so [root] is never dirtied.
    """
    url = remote_url or f"https://x-access-token:{token}@github.com/{repo}.git"
    _git(root, "fetch", "--no-tags", url, base)
    base_sha = _git(root, "rev-parse", "FETCH_HEAD").stdout.strip()

    existing_branch_sha = ""
    existing_branch_parent = ""
    existing_branch_tree = ""
    branch_fetch = _git(root, "fetch", "--no-tags", url, f"refs/heads/{branch}", check=False)
    if branch_fetch.returncode == 0:
        existing_branch_sha = _git(root, "rev-parse", "FETCH_HEAD").stdout.strip()
        parent_res = _git(root, "rev-parse", "--verify", f"{existing_branch_sha}^", check=False)
        if parent_res.returncode == 0:
            existing_branch_parent = parent_res.stdout.strip()
        existing_branch_tree = _git(root, "rev-parse", f"{existing_branch_sha}^{{tree}}").stdout.strip()

    with tempfile.TemporaryDirectory(prefix="post-merge-") as tmp_dir:
        wt = Path(tmp_dir) / "wt"
        _git(root, "worktree", "add", "--detach", str(wt), base_sha)
        try:
            result = apply(wt, day)
            if not result.has_work:
                return result, "", None, False
            sha = _commit_staged(wt, result)
            if not sha:
                return result, "", None, False
            new_tree = _git(wt, "rev-parse", f"{sha}^{{tree}}").stdout.strip()
            existing_pr = _find_open_maintenance_pr(root, repo, token, branch, base)
            if (
                existing_pr is not None
                and existing_branch_parent == base_sha
                and existing_branch_tree == new_tree
            ):
                return result, existing_branch_sha, existing_pr, False

            _git(wt, "push", "--force", url, f"HEAD:refs/heads/{branch}")
            title = commit_title(result)
            body = pr_body(result)
            if existing_pr is not None:
                _gh(
                    root,
                    "pr", "edit", str(existing_pr),
                    "--repo", repo,
                    "--title", title,
                    "--body", body,
                    token=token,
                )
                return result, sha, existing_pr, True

            created_url = _gh(
                root,
                "pr", "create",
                "--repo", repo,
                "--base", base,
                "--head", branch,
                "--title", title,
                "--body", body,
                token=token,
            )
            match = re.search(r"/pull/(\d+)\b", created_url)
            pr_number = int(match.group(1)) if match else _find_open_maintenance_pr(root, repo, token, branch, base)
            return result, sha, pr_number, True
        finally:
            _git(root, "worktree", "remove", "--force", str(wt), check=False)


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

    if args.no_push:
        result = apply(root, day)
        if not result.has_work:
            print(f"post_merge: nothing to do on {day}")
            return 0
        entries = sum(len(v) for v in result.compiled.values())
        print(f"post_merge: compiled {entries} fragment(s) under {day}; "
              f"version {result.version_old} -> {result.version_new}")
        _commit_staged(root, result)
        print("post_merge: committed locally (--no-push)")
        return 0

    if not args.repo:
        parser.error("--repo or GITHUB_REPOSITORY is required to push")
    token = os.environ.get("GH_TOKEN", "")
    if not token:
        parser.error("GH_TOKEN is required to push")

    result, sha, pr_number, changed = sync_maintenance_pr(root, args.repo, token, day)
    if not result.has_work:
        print(f"post_merge: nothing to do on {day}")
        return 0
    entries = sum(len(v) for v in result.compiled.values())
    if not changed:
        print(f"post_merge: maintenance PR #{pr_number} ({MAINTENANCE_BRANCH} @ {sha[:7]}) already up to date")
        return 0
    print(f"post_merge: compiled {entries} fragment(s) under {day}; "
          f"version {result.version_old} -> {result.version_new}")
    print(f"post_merge: synced maintenance PR #{pr_number} ({MAINTENANCE_BRANCH} @ {sha[:7]}) targeting {BASE_BRANCH}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
