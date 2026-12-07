"""Optional per-commit git numstat enrichment. Paths never leave this module."""
from __future__ import annotations

from collections.abc import Iterable
from pathlib import Path
import os
import re
import subprocess
from tempfile import TemporaryFile

from . import Record, commit

MAX_COMMITS = 16
MAX_NUMSTAT_BYTES = 1_000_000
AREAS = {"lib", "test", "integration_test", "packages", "assets", "web", "android",
         "ios", "linux", "macos", "windows", "specs", "doc", "docs", "scripts", ".github", ".agents"}
SLUG = re.compile(r"(?:https://github\.com/|ssh://git@github\.com/|git@github\.com:)"
                  r"([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)")


def git(root: Path, *args: str) -> bytes:
    try:
        with TemporaryFile() as output:
            subprocess.run(
                ["git", "-C", str(root), *args], stdin=subprocess.DEVNULL, stdout=output,
                stderr=subprocess.DEVNULL, check=True, timeout=3,
                env={**os.environ, "GIT_NO_LAZY_FETCH": "1", "GIT_OPTIONAL_LOCKS": "0"},
            )
            output.seek(0)
            data = output.read(MAX_NUMSTAT_BYTES + 1)
            return data if len(data) <= MAX_NUMSTAT_BYTES else b""
    except (OSError, subprocess.SubprocessError):
        return b""


def repository_slug(root: Path) -> str | None:
    url = git(root, "config", "--get", "remote.origin.url").decode(errors="replace").strip()
    match = SLUG.fullmatch(url.rstrip("/"))
    return match[1].removesuffix(".git").casefold() if match else None


def summarize(root: Path, commits: Iterable[str]) -> Record:
    """Sum changes across up to 16 unique commit objects, including binary files."""
    revisions = dict.fromkeys(filter(None, map(commit, commits)))
    seen = set()
    areas = set()
    files = insertions = deletions = 0
    for revision in list(revisions)[:MAX_COMMITS]:
        resolved = git(root, "rev-parse", "--verify", "--end-of-options", f"{revision}^{{commit}}").strip()
        if not commit(resolved.decode(errors="replace")) or resolved in seen:
            continue
        seen.add(resolved)
        # Local refs and detached HEAD count. A dangling object alone does not.
        refs = git(root, "for-each-ref", "--count=1", "--contains", resolved.decode("ascii"),
                   "--format=%(objectname)", "refs/heads", "refs/remotes", "refs/tags")
        head = git(root, "merge-base", resolved.decode("ascii"), "HEAD").strip() if not refs else b""
        if not refs and head != resolved:
            continue
        stats = git(root, "show", "--format=", "--numstat", "-z", "--no-renames",
                    "--no-ext-diff", "--no-textconv", "--diff-merges=first-parent",
                    resolved.decode("ascii"), "--")
        for entry in stats.split(b"\0"):
            fields = entry.split(b"\t", 2)
            if len(fields) != 3:
                continue
            added, removed, path = fields
            area = path.decode(errors="replace").split("/", 1)[0]
            areas.add(area if area in AREAS else "other")
            files += 1
            insertions += int(added) if added.isdigit() else 0
            deletions += int(removed) if removed.isdigit() else 0
    summary = {"files_changed": files, "insertions": insertions, "deletions": deletions,
               "areas": sorted(areas)}
    return summary if files else {}
