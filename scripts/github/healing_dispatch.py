#!/usr/bin/env python3
"""Shared bounded healing workflow dispatch and marker helpers (#595)."""

from __future__ import annotations

import os
import re
import subprocess
from pathlib import Path
from typing import Any, Callable

ROOT = Path(__file__).resolve().parents[2]

FINGERPRINT_MARKER_RE = re.compile(r"<!--\s*healing-fingerprint:(sha256:[0-9a-f]{64})\s*-->")
ATTEMPT_MARKER_RE = re.compile(r"<!--\s*healing-attempt:(\d+)\s*-->")
DISPATCHED_FINGERPRINT_MARKER_RE = re.compile(
    r"<!--\s*healing-dispatched-fingerprint:(sha256:[0-9a-f]{64})\s*-->"
)
EXHAUSTED_MARKER = "<!-- healing-exhausted -->"


def extract_fingerprint(body: str) -> str | None:
    """Return the first healing fingerprint embedded in an issue or PR body."""
    match = FINGERPRINT_MARKER_RE.search(body or "")
    return match.group(1) if match else None


def count_healing_attempts(comments: list[dict[str, Any]]) -> int:
    """Return the highest healing-attempt counter recorded on an issue."""
    attempts = 0
    for comment in comments:
        body = comment.get("body") or ""
        for match in ATTEMPT_MARKER_RE.finditer(body):
            attempts = max(attempts, int(match.group(1)))
    return attempts


def extract_dispatched_fingerprints(comments: list[dict[str, Any]]) -> set[str]:
    """Return every fingerprint already dispatched for repair on an issue."""
    dispatched: set[str] = set()
    for comment in comments:
        body = comment.get("body") or ""
        for match in DISPATCHED_FINGERPRINT_MARKER_RE.finditer(body):
            dispatched.add(match.group(1))
    return dispatched


def has_exhausted_marker(comments: list[dict[str, Any]]) -> bool:
    """Return True if an attempt-exhaustion comment was already posted."""
    return any(EXHAUSTED_MARKER in (comment.get("body") or "") for comment in comments)


def build_dispatch_command(number: int, *, ref: str = "develop", repo: str | None = None) -> list[str]:
    """Build the `gh workflow run` argument list (without leading `gh`) for bounded healing."""
    repo_slug = repo if repo is not None else (os.environ.get("GITHUB_REPOSITORY") or "")
    repo_args = ["--repo", repo_slug] if repo_slug else []
    return [
        "workflow",
        "run",
        "agent-ops.yml",
        *repo_args,
        "--ref",
        ref,
        "-f",
        "operation=implement",
        "-f",
        f"issue={number}",
        "-f",
        "healing_mode=true",
    ]


def dispatch_env() -> dict[str, str] | None:
    """Return a gh environment that prefers GH_DISPATCH_TOKEN for workflow dispatch.

    Issue mutations may run under the Agent App token, but that App deliberately
    lacks the Actions/Workflows permission, so `gh workflow run` needs a separate
    token with `actions: write` (the job's github.token). Returns None when no
    dispatch token is configured so callers inherit the ambient environment.
    """
    token = os.environ.get("GH_DISPATCH_TOKEN")
    if not token:
        return None
    env = dict(os.environ)
    env["GH_TOKEN"] = token
    return env


def dispatch_healing(
    number: int,
    *,
    ref: str = "develop",
    repo: str | None = None,
    cwd: Path = ROOT,
    runner: Callable[[list[str]], subprocess.CompletedProcess[str]] | None = None,
) -> subprocess.CompletedProcess[str]:
    """Dispatch `agent-ops.yml` (`operation=implement`, `healing_mode=true`) for [number] on [ref]."""
    args = build_dispatch_command(number, ref=ref, repo=repo)
    if runner is not None:
        return runner(args)
    return subprocess.run(
        ["gh", *args],
        cwd=cwd,
        capture_output=True,
        text=True,
        check=True,
        env=dispatch_env(),
    )
