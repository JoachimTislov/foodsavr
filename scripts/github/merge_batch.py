#!/usr/bin/env python3
"""Linear batch integration helpers for the merge gate.

Stacks up to K ready, already-validated PRs linearly onto a temporary
`integration/batch-*` branch off `develop`, opens one integration PR so CI runs
once on the combined stack, and rebase-merges into `develop` to preserve a
strictly linear history. On CI failure, bisects the batch (shrinking toward size
2) and falls back to single-PR integration so one broken interaction never
wedges the queue.
"""

from __future__ import annotations

import hashlib
import json
import re
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable

BATCH_PREFIX = "integration/batch-"
BATCH_SIZE_VAR = "MERGE_BATCH_SIZE"
DEFAULT_BATCH_SIZE = 4
MAX_BATCH_SIZE = 8
MANIFEST_VERSION = 1
MANIFEST_MARKER = "merge-batch"
RESULT_MARKER = "merge-batch-result"
# Maintenance PRs managed separately that should merge solo rather than join batches.
EXCLUDED_HEAD_REFS = frozenset({"chore/post-merge-changelog-version"})

_MANIFEST_RE = re.compile(
    rf"<!--\s*{re.escape(MANIFEST_MARKER)}:\s*(\{{.*?\}})\s*-->",
    re.DOTALL,
)
_RESULT_RE = re.compile(
    rf"<!--\s*{re.escape(RESULT_MARKER)}:\s*(\{{.*?\}})\s*-->",
    re.DOTALL,
)
_FENCE_RE = re.compile(r"```.*?```", re.DOTALL)
_HTML_COMMENT_RE = re.compile(r"<!--.*?-->", re.DOTALL)
# Matches a closing clause such as "Closes: #12", "Fixes #12, #13", or "Resolves #12 and #13".
_CLOSING_CLAUSE_RE = re.compile(
    r"(?i)\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)\s*:?\s*"
    r"(#\d+(?:\s*(?:,|and)\s*(?:(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)\s*:?\s*)?#\d+)*)"
)
_ISSUE_NUM_RE = re.compile(r"#(\d+)")
_DOOR_RE = re.compile(r"(?im)^\s*(?:[-*]\s+)?\*\*Door:\*\*\s*(one-way|two-way)\b")
_BLAST_RE = re.compile(r"(?im)^\s*(?:[-*]\s+)?\*\*Blast Radius:\*\*\s*(low|medium|high)\b")
_MODEL_RE = re.compile(r"(?im)^\s*(?:[-*]\s+)?\*\*Model-Used:\*\*\s*(.+?)\s*$")
_BLAST_RANK = {"low": 0, "medium": 1, "high": 2}


@dataclass(frozen=True)
class BatchMember:
    number: int
    head: str
    commits: int = 0
    title: str = ""
    author: str = ""

    def to_dict(self) -> dict[str, Any]:
        return {
            "number": self.number,
            "head": self.head,
            "commits": self.commits,
            "title": self.title,
            "author": self.author,
        }


@dataclass(frozen=True)
class BatchManifest:
    version: int
    base_sha: str
    members: tuple[BatchMember, ...]

    @property
    def member_key(self) -> tuple[tuple[int, str], ...]:
        return tuple((m.number, m.head) for m in self.members)

    @property
    def member_numbers(self) -> tuple[int, ...]:
        return tuple(m.number for m in self.members)

    @property
    def total_commits(self) -> int:
        return sum(max(0, m.commits) for m in self.members)

    def to_dict(self) -> dict[str, Any]:
        return {
            "version": self.version,
            "base_sha": self.base_sha,
            "members": [m.to_dict() for m in self.members],
        }


@dataclass(frozen=True)
class FailedBatch:
    base_sha: str
    members: tuple[tuple[int, str], ...]


@dataclass(frozen=True)
class StackResult:
    base_sha: str
    tip_sha: str
    tree_oid: str
    stacked: tuple[BatchMember, ...]
    skipped: tuple[tuple[int, str], ...]


def resolve_batch_size(raw: str | int | None) -> int:
    """Resolve max linear batch size (0 or 1 disables batching; clamped to MAX_BATCH_SIZE)."""
    if raw is None:
        return DEFAULT_BATCH_SIZE
    if isinstance(raw, bool):
        return DEFAULT_BATCH_SIZE if raw else 0
    if isinstance(raw, int):
        return 0 if raw < 2 else min(MAX_BATCH_SIZE, raw)
    text = str(raw).strip().lower()
    if not text:
        return DEFAULT_BATCH_SIZE
    if text in {"0", "1", "false", "off", "no"}:
        return 0
    try:
        value = int(text)
    except ValueError:
        return 0
    return 0 if value < 2 else min(MAX_BATCH_SIZE, value)


def normalize_bot(login: str) -> str:
    cleaned = (login or "").strip().lower()
    return cleaned[:-5] if cleaned.endswith("[bot]") else cleaned


def is_batch_branch(head_ref: str) -> bool:
    return bool(head_ref and head_ref.startswith(BATCH_PREFIX))


def is_batch_pr_author(
    author: str,
    *,
    bot: bool = False,
    fork: bool = False,
    owner: str = "",
    batch_bots: frozenset[str] = frozenset(),
) -> bool:
    """Return True only when a non-fork batch PR was opened by the gate app/bot or repo owner."""
    if fork or not author:
        return False
    if bot or author.strip().lower().endswith("[bot]"):
        return normalize_bot(author) in batch_bots
    return bool(owner and author.strip().lower() == owner.strip().lower())


def format_manifest(manifest: BatchManifest) -> str:
    payload = json.dumps(manifest.to_dict(), sort_keys=True, separators=(",", ":"))
    return f"<!-- {MANIFEST_MARKER}: {payload} -->"


def parse_manifest(body: str) -> BatchManifest | None:
    """Parse and validate a `<!-- merge-batch: {...} -->` manifest from a PR body."""
    match = _MANIFEST_RE.search(body or "")
    if not match:
        return None
    try:
        data = json.loads(match.group(1))
    except (ValueError, TypeError):
        return None
    if not isinstance(data, dict):
        return None
    if data.get("version") != MANIFEST_VERSION:
        return None
    base_sha = str(data.get("base_sha") or "").strip()
    raw_members = data.get("members")
    if not base_sha or not isinstance(raw_members, list) or len(raw_members) < 2:
        return None
    members: list[BatchMember] = []
    seen_numbers: set[int] = set()
    for item in raw_members:
        if not isinstance(item, dict):
            return None
        num = item.get("number")
        head = str(item.get("head") or "").strip()
        commits = item.get("commits", 0)
        if not isinstance(num, int) or isinstance(num, bool) or num <= 0 or num in seen_numbers:
            return None
        if not head or not isinstance(commits, int) or isinstance(commits, bool) or commits < 0:
            return None
        seen_numbers.add(num)
        members.append(
            BatchMember(
                number=num,
                head=head,
                commits=commits,
                title=str(item.get("title") or ""),
                author=str(item.get("author") or ""),
            )
        )
    return BatchManifest(version=MANIFEST_VERSION, base_sha=base_sha, members=tuple(members))


def format_result_marker(status: str, manifest: BatchManifest, detail: str = "") -> str:
    payload = {
        "status": status,
        "base_sha": manifest.base_sha,
        "members": [[m.number, m.head] for m in manifest.members],
        "detail": detail,
    }
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":"))
    return f"<!-- {RESULT_MARKER}: {encoded} -->"


def parse_failed_batch(
    body: str,
    comments: list[dict[str, Any]] | tuple[dict[str, Any], ...] = (),
    rollup: str | None = None,
) -> FailedBatch | None:
    """Extract a FailedBatch record from a closed integration batch PR."""
    for comment in reversed(comments):
        text = str(comment.get("body") or "") if isinstance(comment, dict) else ""
        match = _RESULT_RE.search(text)
        if not match:
            continue
        try:
            data = json.loads(match.group(1))
        except (ValueError, TypeError):
            continue
        if not isinstance(data, dict) or data.get("status") != "failed":
            continue
        raw_members = data.get("members")
        base_sha = str(data.get("base_sha") or "").strip()
        if not isinstance(raw_members, list) or len(raw_members) < 2:
            continue
        pairs: list[tuple[int, str]] = []
        valid = True
        for pair in raw_members:
            if (
                not isinstance(pair, list)
                or len(pair) != 2
                or not isinstance(pair[0], int)
                or isinstance(pair[0], bool)
                or not str(pair[1] or "").strip()
            ):
                valid = False
                break
            pairs.append((pair[0], str(pair[1]).strip()))
        if valid and pairs:
            return FailedBatch(base_sha=base_sha, members=tuple(pairs))

    if rollup == "FAILURE":
        manifest = parse_manifest(body)
        if manifest is not None:
            return FailedBatch(base_sha=manifest.base_sha, members=manifest.member_key)
    return None


def extract_closing_issues(body: str) -> list[int]:
    """Return deduplicated issue numbers closed by a PR body, ignoring code blocks/comments."""
    cleaned = _FENCE_RE.sub("", body or "")
    cleaned = _HTML_COMMENT_RE.sub("", cleaned)
    found: list[int] = []
    for match in _CLOSING_CLAUSE_RE.finditer(cleaned):
        for num_match in _ISSUE_NUM_RE.finditer(match.group(1)):
            num = int(num_match.group(1))
            if num not in found:
                found.append(num)
    return found


def collect_pr_metadata(source_prs: list[Any]) -> tuple[list[int], str, str, list[str]]:
    """Aggregate closing issues, door, blast radius, and models across constituent PRs."""
    issues: list[int] = []
    door = "two-way"
    blast = "low"
    models: list[str] = []
    for pr in source_prs:
        body = getattr(pr, "body", "") or ""
        for issue in extract_closing_issues(body):
            if issue not in issues:
                issues.append(issue)
        door_match = _DOOR_RE.search(body)
        if door_match and door_match.group(1).lower() == "one-way":
            door = "one-way"
        blast_match = _BLAST_RE.search(body)
        if blast_match:
            cand = blast_match.group(1).lower()
            if _BLAST_RANK.get(cand, 0) > _BLAST_RANK.get(blast, 0):
                blast = cand
        model_match = _MODEL_RE.search(body)
        if model_match:
            val = model_match.group(1).strip()
            if val and not val.startswith("<!--") and val not in models:
                models.append(val)
    return issues, door, blast, models or ["merge-gate"]


def make_batch_branch_name(base_sha: str, members: tuple[BatchMember, ...] | list[BatchMember]) -> str:
    """Build a short deterministic `integration/batch-*` branch name."""
    sig_input = f"{base_sha}:" + ",".join(f"{m.number}@{m.head}" for m in members)
    digest = hashlib.sha256(sig_input.encode("utf-8")).hexdigest()[:8]
    return f"{BATCH_PREFIX}{base_sha[:7]}-{digest}"


def render_batch_pr_title(members: tuple[BatchMember, ...] | list[BatchMember]) -> str:
    nums = ", ".join(f"#{m.number}" for m in members)
    title = f"chore(ci): integrate batch ({nums})"
    return title if len(title) <= 120 else f"chore(ci): integrate batch ({len(members)} PRs)"


def render_batch_pr_body(
    manifest: BatchManifest,
    source_prs: dict[int, Any],
    skipped: tuple[tuple[int, str], ...] | list[tuple[int, str]] = (),
) -> str:
    """Render a template-compliant batch PR body with native `Closes:` lines and manifest."""
    ordered_prs = [source_prs[m.number] for m in manifest.members if m.number in source_prs]
    issues, door, blast, models = collect_pr_metadata(ordered_prs)

    lines = [
        "### Summary",
        "",
        f"Linearly integrates {len(manifest.members)} ready PR(s) onto `develop` (`{manifest.base_sha[:7]}`) "
        "in a single CI pass while preserving strictly linear rebase history:",
        "",
    ]
    for m in manifest.members:
        title = m.title or getattr(source_prs.get(m.number), "title", "") or f"PR #{m.number}"
        lines.append(f"- #{m.number} — {title} (`{m.head[:7]}`, {m.commits} commit(s))")
    if skipped:
        lines.append("")
        lines.append("Skipped from this batch (will retry on a later round):")
        for num, reason in skipped:
            lines.append(f"- #{num}: {reason}")
    if issues:
        lines.append("")
        for issue in issues:
            lines.append(f"Closes: #{issue}")
    lines += [
        "",
        f"**Model-Used:** {', '.join(models)}",
        "",
        "### Evidence",
        "",
        "- Every constituent PR passed its own PR metadata (`agentctl check-pr`), review policy, and initial checks.",
        "- Full `Pull Request` CI runs once on this combined linear stack before rebase-merge into `develop`.",
        "",
        "### Merge danger",
        "",
        f"**Door:** {door} (linear rebase-only integration; every constituent commit stays individually revertable)",
        f"**Blast Radius:** {blast} (union of constituent PR scopes)",
        "",
        format_manifest(manifest),
        "",
    ]
    return "\n".join(lines)


def select_batch_candidates(
    eligible_behind: list[Any],
    batch_size: int,
    failed_batches: list[FailedBatch] | tuple[FailedBatch, ...] = (),
) -> tuple[list[Any], str]:
    """Choose the next batch slice from `eligible_behind`, bisecting past failed combinations.

    Returns ``(candidates, note)``. An empty list means bisect reached size 2 and
    failed, so the caller must fall back to single-PR integration.
    """
    if batch_size < 2 or len(eligible_behind) < 2:
        return [], "insufficient eligible PRs for batching"

    failed_keys = {fb.members for fb in failed_batches}
    candidates = list(eligible_behind[:batch_size])
    bisected = False

    while len(candidates) >= 2:
        key = tuple((p.number, p.head) for p in candidates)
        if key not in failed_keys:
            nums = ", ".join(f"#{p.number}" for p in candidates)
            note = (
                f"bisecting failed batch → trying {nums}"
                if bisected
                else f"batching {len(candidates)} ready PRs ({nums})"
            )
            return candidates, note
        if len(candidates) == 2:
            nums = ", ".join(f"#{p.number}" for p in candidates)
            return [], f"batch ({nums}) already failed at size 2; falling back to single-PR integration"
        next_len = max(2, len(candidates) // 2)
        candidates = candidates[:next_len]
        bisected = True

    return [], "falling back to single-PR integration"


def map_landed_commits(
    commits_newest_first: list[str],
    members: tuple[BatchMember, ...],
) -> dict[int, list[str]]:
    """Map rebase-merged commit SHAs on `develop` back to each constituent PR in order."""
    expected = sum(max(0, m.commits) for m in members)
    if expected <= 0 or len(commits_newest_first) < expected:
        return {}
    ordered = list(reversed(commits_newest_first[:expected]))
    mapping: dict[int, list[str]] = {}
    idx = 0
    for m in members:
        count = max(0, m.commits)
        mapping[m.number] = ordered[idx : idx + count]
        idx += count
    return mapping


def render_member_close_comment(
    batch_pr_number: int,
    landed_shas: list[str],
    tip_sha: str,
) -> str:
    """Comment posted when closing a source PR whose commits landed via a batch PR."""
    if landed_shas:
        sha_text = ", ".join(f"`{sha[:7]}`" for sha in landed_shas)
        commit_part = f"commits: {sha_text}"
    else:
        commit_part = f"tip: `{tip_sha[:7]}`"
    return (
        f"Integrated into `develop` via linear batch PR #{batch_pr_number} ({commit_part}).\n\n"
        "Closing this PR because GitHub's rebase-merge rewrites commit SHAs on the batch branch."
    )


def stack_candidates_in_worktree(
    work: Path,
    base_branch: str,
    candidates: list[Any],
    git_fn: Callable[..., subprocess.CompletedProcess[str]],
) -> StackResult:
    """Fetch `base_branch` and linearly cherry-pick each candidate PR onto it in `work`.

    Skips any PR whose head moved, contains merge commits, or conflicts with the
    accumulated stack so remaining candidates can still stack cleanly.
    """
    git_fn(work, "fetch", "--no-tags", "origin", f"refs/heads/{base_branch}:refs/remotes/origin/{base_branch}", network=True)
    base_sha = git_fn(work, "rev-parse", f"refs/remotes/origin/{base_branch}").stdout.strip()
    tip_sha = base_sha
    stacked: list[BatchMember] = []
    skipped: list[tuple[int, str]] = []

    for pr in candidates:
        pr_ref = f"refs/remotes/origin/pr-{pr.number}"
        fetched = git_fn(
            work,
            "fetch",
            "--no-tags",
            "origin",
            f"refs/pull/{pr.number}/head:{pr_ref}",
            network=True,
            check=False,
        )
        if fetched.returncode != 0:
            skipped.append((pr.number, "could not fetch PR ref"))
            continue
        fetched_head = git_fn(work, "rev-parse", pr_ref).stdout.strip()
        if fetched_head != pr.head:
            skipped.append((pr.number, f"head moved from {pr.head[:7]} to {fetched_head[:7]}"))
            continue
        mb_proc = git_fn(work, "merge-base", f"refs/remotes/origin/{base_branch}", fetched_head, check=False)
        if mb_proc.returncode != 0:
            skipped.append((pr.number, f"no merge-base with {base_branch}"))
            continue
        merge_base = mb_proc.stdout.strip()
        merges_out = git_fn(work, "rev-list", "--merges", f"{merge_base}..{fetched_head}").stdout.strip()
        if merges_out:
            skipped.append((pr.number, "contains merge commits"))
            continue
        commits_out = git_fn(work, "rev-list", "--reverse", f"{merge_base}..{fetched_head}").stdout.strip()
        commit_list = [c for c in commits_out.splitlines() if c]
        if not commit_list:
            skipped.append((pr.number, "no commits ahead of base"))
            continue

        git_fn(work, "checkout", "-q", "--detach", tip_sha)
        cp = git_fn(work, "cherry-pick", f"{merge_base}..{fetched_head}", check=False)
        if cp.returncode != 0:
            git_fn(work, "cherry-pick", "--abort", check=False)
            git_fn(work, "reset", "--hard", "-q", tip_sha, check=False)
            skipped.append((pr.number, "conflicts with batch stack"))
            continue

        new_tip = git_fn(work, "rev-parse", "HEAD").stdout.strip()
        applied_count = int(git_fn(work, "rev-list", "--count", f"{tip_sha}..{new_tip}").stdout.strip() or "0")
        if applied_count <= 0:
            git_fn(work, "reset", "--hard", "-q", tip_sha, check=False)
            skipped.append((pr.number, "empty after rebase onto stack"))
            continue
        tip_sha = new_tip
        stacked.append(
            BatchMember(
                number=pr.number,
                head=pr.head,
                commits=applied_count,
                title=getattr(pr, "title", "") or "",
                author=getattr(pr, "author", "") or "",
            )
        )

    git_fn(work, "checkout", "-q", "--detach", tip_sha)
    tree_oid = git_fn(work, "rev-parse", "HEAD^{tree}").stdout.strip()
    return StackResult(
        base_sha=base_sha,
        tip_sha=tip_sha,
        tree_oid=tree_oid,
        stacked=tuple(stacked),
        skipped=tuple(skipped),
    )
