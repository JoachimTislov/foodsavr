#!/usr/bin/env python3
"""Merge gate: integrate ready, revertable PRs into develop, one at a time.

Level-triggered: every run reads the whole open-PR queue, oldest first, and takes
the next safe step (ADR 0006, ADR 0007). Dry run by default; ``--apply`` mutates.
No label opts a PR in or holds it (#625): every non-draft PR from a trusted author
in this repository is a candidate, and converting a PR to draft holds it.

Two repository variables pick the gate's mode (#921). ``AUTO_MERGE`` owns
integration: unset, empty or ``false`` (any case) is off, and the gate merges
nothing, so the owner merges directly; any other value is on. While the ADR 0012
switch below is active, an unset ``AUTO_MERGE`` defaults on, so an explicit
``AUTO_MERGE=false`` is the emergency pause. ``AGENT_REVIEW`` owns automatic
reviews: unset, empty or ``false`` (any case) is off, and a merge needs no
review attestation; any other value is on, so a head-bound attestation at the
required tier is required. Manual review requests (`@foodsavr-agent review`,
dispatch) run regardless of ``AGENT_REVIEW``.

A PR matching an owner-merge rule (``.agents/reviews/owner-merge.json``, read through
``pr_review.classify_pr``) is reported as ``owner merge`` and never merged by the gate.

Repository variable ``RISK_BYPASS`` is the ADR 0012 pre-production risk bypass
(#645, #949): while it holds ``<severity>;<YYYY-MM-DD>`` with a date of today or
later, the owner-merge rules whose severity is at or below the named blast-radius
ceiling do not block (``all`` accepts everything), unless the PR also hits a kept
hold the ADR keeps (``KEPT_HOLD_PATHS``, new spec concepts, a truncated file list),
which lifts only at ``all``. Every bypassed merge prints a ``risk-bypass`` event
and comments on the PR.
"""

from __future__ import annotations

import argparse
import base64
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass, field, replace
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
import tuning  # noqa: E402
import gitguardian_followup  # noqa: E402
import merge_batch  # noqa: E402
from checks import (  # noqa: E402
    FAILED,
    QUEUE_CHECK,
    Readiness,
    fetch_pr_contexts,
    queue_check_state,
    readiness,
    review_check_state,
    rollup_state,
)
from release_topology import TOPOLOGY_CHANNELS  # noqa: E402
try:
    from scripts.github import pr_review
except ImportError:
    try:
        import pr_review  # type: ignore[no-redef]
    except ImportError:
        _spec = importlib.util.spec_from_file_location("pr_review", Path(__file__).with_name("pr_review.py"))
        assert _spec is not None and _spec.loader is not None
        pr_review = importlib.util.module_from_spec(_spec)  # type: ignore[assignment]
        sys.modules["pr_review"] = pr_review
        _spec.loader.exec_module(pr_review)

TRAIN_PREFIX = "merge-train/pr-"
DEFAULT_TRAIN_DEPTH = 3
MAX_TRAIN_DEPTH = 5
BATCH_PREFIX = merge_batch.BATCH_PREFIX
BATCH_SIZE_VAR = merge_batch.BATCH_SIZE_VAR
DEFAULT_BATCH_SIZE = merge_batch.DEFAULT_BATCH_SIZE
MAX_BATCH_SIZE = merge_batch.MAX_BATCH_SIZE
BASE = "develop"
DEPENDABOT = "dependabot"
TRUSTED_ASSOCIATIONS = frozenset({"OWNER", "MEMBER", "COLLABORATOR"})
DEFAULT_TRUSTED_BOTS = frozenset({DEPENDABOT, "github-actions"})
ACTIVE = {"queued", "in_progress", "waiting", "requested", "pending"}
REBASE_COMMAND = "@dependabot rebase"
REFUSAL = re.compile(
    r"can't rebase|cannot rebase|edited by someone other than Dependabot"
    r"|only users with push access",
    re.IGNORECASE,
)
# Paths whose change invalidates running PR checks (mirrors the workflow scopes).
SCOPE = ("lib/", "packages/", "web/", "assets/", "android/", "test/", "integration_test/", "test_driver/",
         "pubspec.", "analysis_options.yaml", ".github/")
# ADR 0012 pre-production risk bypass (#645, #949). The switch value is
# ``<severity>;<until-date>``; a ceiling lifts the owner-merge rules at or below that
# blast-radius severity, and the kept holds below stay until the ceiling is ``all``.
RISK_BYPASS_VAR = "RISK_BYPASS"
# Outcome prefix of a merge the readiness rule (#635) stopped on the live head.
NOT_READY = "not ready"
# Branch-ruleset refusal for a head behind the base (#947): the strict up-to-date
# policy makes GitHub refuse even an API rebase-merge, so the gate rebases instead.
NOT_UP_TO_DATE = re.compile(r"not up to date with the base branch", re.IGNORECASE)
# Long-lived branches whose GitGuardian checks get a follow-up issue.
FOLLOW_UP_BRANCHES = (BASE, *TOPOLOGY_CHANNELS["full-channels"])
KEPT_HOLD_PATHS = {
    "secrets": ("scripts/secrets/", "scripts/human/"),
    "production": (".github/workflows/release.yml", "scripts/github/promote_release.py", "infra/terraform/gcp/"),
    "protected-branches": ("infra/terraform/github/", ".agents/github/default-branch-ruleset.json"),
}
# A file added under these roots is a new spec concept or shape (ADR 0002, ADR 0004).
SPEC_CONCEPT_PATHS = ("specs/", "schemas/", "registries/", "contracts/")
BYPASS_MARKER = "merge-gate-risk-bypass"
STALL_AFTER = timedelta(minutes=60)
QUEUE_START_GRACE = timedelta(minutes=10)
REBASE_WAIT = timedelta(minutes=30)
# Written by agent-ops.yml when an implement run did not succeed, such as a run paused
# on a provider usage limit: its patch may be half-finished (#516).
INCOMPLETE_RUN = re.compile(r"<!--\s*agent-run:\s*incomplete\s*-->", re.IGNORECASE)
AUTO_MERGE_VAR = "AUTO_MERGE"
AGENT_REVIEW_VAR = "AGENT_REVIEW"
# Shown when the ADR 0012 bypass holds while AUTO_MERGE is explicitly false (#921).
BYPASS_PAUSE_WARNING = (
    f"{RISK_BYPASS_VAR} is active but {AUTO_MERGE_VAR}=false: the gate merges nothing while the bypass holds."
)
BUMP = re.compile(r"\bfrom v?(\d+)\.(\d+)(?:\.(\d+))?\S* to v?(\d+)\.(\d+)(?:\.(\d+))?", re.IGNORECASE)

TRAIN_REFS_QUERY = """
query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) {
    refs(refPrefix: "refs/heads/merge-train/", first: 30) {
      nodes {
        name
        prefix
        target {
          ... on Commit {
            oid
            tree { oid }
            statusCheckRollup {
              contexts(first: 100) {
                nodes {
                  __typename
                  ... on CheckRun { name status conclusion startedAt checkSuite { app { slug } workflowRun { databaseId workflow { name } } } }
                  ... on StatusContext { context state }
                }
              }
            }
          }
        }
      }
    }
  }
}
"""

CLOSED_BATCH_QUERY = """
query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) {
    pullRequests(states: CLOSED, baseRefName: "develop", last: 15) {
      nodes {
        number
        headRefName
        isCrossRepository
        body
        author { __typename login }
        commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 100) { nodes {
          __typename
          ... on CheckRun { name status conclusion startedAt databaseId checkSuite { app { slug } workflowRun { databaseId workflow { name } } } }
          ... on StatusContext { context state }
        } } } } } }
        comments(last: 10) { nodes { body } }
      }
    }
  }
}
"""

QUERY = """
query($owner: String!, $name: String!, $cursor: String) {
  repository(owner: $owner, name: $name) {
    pullRequests(states: OPEN, baseRefName: "develop", first: 30, after: $cursor,
                 orderBy: {field: CREATED_AT, direction: ASC}) {
      pageInfo { hasNextPage endCursor }
      nodes {
        id number title body isDraft isCrossRepository mergeStateStatus
        authorAssociation reviewDecision headRefName headRefOid baseRefOid
        additions deletions changedFiles
        author { __typename login }
        labels(first: 50) { nodes { name } }
        files(first: 100) { pageInfo { hasNextPage } nodes { path changeType } }
        reviewThreads(first: 100) { pageInfo { hasNextPage } nodes { isResolved isOutdated } }
        reviews(last: 30) {
          nodes {
            state body submittedAt authorAssociation
            author { login __typename }
            commit { oid }
          }
        }
        commits(last: 1) { nodes { commit { committedDate statusCheckRollup { contexts(first: 100) { nodes {
          __typename
          ... on CheckRun { name status conclusion startedAt databaseId checkSuite { app { slug } workflowRun { databaseId workflow { name } } } }
          ... on StatusContext { context state }
        } } } } } }
        timelineItems(itemTypes: [READY_FOR_REVIEW_EVENT], last: 1) {
          nodes { __typename ... on ReadyForReviewEvent { createdAt } }
        }
        comments(last: 50) { nodes { body createdAt authorAssociation author { login __typename } } }
      }
    }
  }
}
"""


@dataclass
class Review:
    state: str
    author: str = ""
    bot: bool = False
    author_association: str = "NONE"
    commit_oid: str = ""
    body: str = ""
    submitted_at: datetime | None = None
    tier: str | None = None


@dataclass
class PR:
    number: int
    node_id: str
    title: str
    head: str
    merge_state: str
    rollup: str | None
    head_time: datetime
    base: str = ""
    head_ref: str = ""
    draft: bool = False
    fork: bool = False
    author: str = ""
    bot: bool = False
    author_association: str = "NONE"
    labels: set[str] = field(default_factory=set)
    body: str = ""
    review_decision: str | None = None
    open_threads: int = 0
    threads_truncated: bool = False
    ready_at: datetime | None = None
    queue_ok: bool = False
    queue_running: bool = False
    review_running: bool = False
    review_started_at: datetime | None = None
    rebase_requested: datetime | None = None
    rebase_refused: bool = False
    additions: int = 0
    deletions: int = 0
    changed_files: int = 0
    files: list[str] = field(default_factory=list)
    files_truncated: bool = False
    added_files: list[str] = field(default_factory=list)
    reviews: list[Review | dict[str, Any]] = field(default_factory=list)
    comments: list[dict[str, Any]] = field(default_factory=list)
    patch_id: str | None = None
    gitguardian_runs: tuple[int, ...] = ()

    @property
    def moves_scope(self) -> bool:
        """True when merging this PR could invalidate another PR's running checks."""
        if self.files_truncated or not self.files:
            return True
        return any(
            not f.startswith("assets/changelog/") and (f.startswith(SCOPE) or f.endswith(".dart"))
            for f in self.files
        )

    @property
    def dependabot(self) -> bool:
        return self.bot and normalize_bot(self.author) == DEPENDABOT

    @property
    def activity_at(self) -> datetime:
        """When the PR last became a candidate: its head commit, or later when it was marked ready."""
        return max(self.head_time, self.ready_at) if self.ready_at else self.head_time


@dataclass
class Plan:
    actions: list[tuple[str, Any]]
    report: list[tuple[int, str, str]]


@dataclass
class TrainSlot:
    pr: PR
    branch: str
    push: bool


@dataclass
class TrainPlan:
    slots: list[TrainSlot]
    delete_refs: list[str]


@dataclass
class TrainRefState:
    branch: str
    tree_oid: str = ""
    rollup: str | None = None


def normalize_bot(login: str) -> str:
    cleaned = login.strip().lower()
    return cleaned[:-5] if cleaned.endswith("[bot]") else cleaned


def trusted_bot_set(extra: list[str] | None = None) -> frozenset[str]:
    bots = set(DEFAULT_TRUSTED_BOTS)
    for raw in [
        os.environ.get("AGENT_APP_SLUG", ""),
        os.environ.get("RELEASE_GATE_APP_SLUG", ""),
        *os.environ.get("TRUSTED_BOTS", "").split(","),
        *(extra or []),
    ]:
        normalized = normalize_bot(raw)
        if normalized:
            bots.add(normalized)
    return frozenset(bots)


def batch_bot_set(extra: list[str] | None = None) -> frozenset[str]:
    """Bots allowed to author gate-managed `integration/batch-*` PRs."""
    bots = {"github-actions"}
    for raw in [os.environ.get("RELEASE_GATE_APP_SLUG", ""), *(extra or [])]:
        normalized = normalize_bot(raw)
        if normalized:
            bots.add(normalized)
    return frozenset(bots)


def is_trusted_author(
    pr: PR,
    owner: str = "",
    trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
) -> bool:
    """Return True only for non-fork PRs opened by trusted maintainers or allowlisted bots."""
    if pr.fork or not pr.author:
        return False
    if pr.bot:
        return normalize_bot(pr.author) in trusted_bots
    if owner and pr.author.lower() == owner.lower():
        return True
    return pr.author_association in TRUSTED_ASSOCIATIONS


def parse_time(value: str) -> datetime:
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def bump_kind(title: str) -> str | None:
    match = BUMP.search(title)
    if not match:
        return None
    old = [int(part or 0) for part in match.groups()[:3]]
    new = [int(part or 0) for part in match.groups()[3:]]
    if new[0] != old[0] or (old[0] == 0 and new[1] != old[1]):
        return "major"
    return "minor" if new[1] != old[1] else "patch"


def from_node(node: dict[str, Any]) -> PR:
    commit = (node["commits"]["nodes"] or [{}])[0].get("commit", {})
    contexts = ((commit.get("statusCheckRollup") or {}).get("contexts") or {}).get("nodes", [])
    rollup = rollup_state(contexts)
    queue_ok, queue_running = queue_check_state(contexts)
    review_running, review_started_at = review_check_state(contexts)
    head_time = parse_time(commit["committedDate"]) if commit.get("committedDate") else datetime.now(timezone.utc)
    timeline = (node.get("timelineItems") or {}).get("nodes") or []
    ready_times = [
        parse_time(n["createdAt"])
        for n in timeline
        if n.get("__typename") == "ReadyForReviewEvent" and n.get("createdAt")
    ]
    comments = (node.get("comments") or {}).get("nodes") or []
    requested = [parse_time(c["createdAt"]) for c in comments if (c.get("body") or "").strip() == REBASE_COMMAND]
    refused = [
        parse_time(c["createdAt"])
        for c in comments
        if normalize_bot((c.get("author") or {}).get("login") or "") == DEPENDABOT
        and REFUSAL.search(c.get("body") or "")
    ]
    review_threads = node.get("reviewThreads") or {}
    thread_nodes = review_threads.get("nodes") or []
    threads_truncated = bool((review_threads.get("pageInfo") or {}).get("hasNextPage"))

    files_obj = node.get("files") or {}
    file_nodes = files_obj.get("nodes") or []
    files = [f["path"] for f in file_nodes if isinstance(f, dict) and f.get("path")]
    added_files = [
        f["path"] for f in file_nodes if isinstance(f, dict) and f.get("path") and f.get("changeType") == "ADDED"
    ]
    files_truncated = bool((files_obj.get("pageInfo") or {}).get("hasNextPage"))

    raw_reviews = (node.get("reviews") or {}).get("nodes") or []
    reviews: list[Review | dict[str, Any]] = []
    for r in raw_reviews:
        if not isinstance(r, dict):
            continue
        r_author = r.get("author") or {}
        r_login = r_author.get("login", "") if isinstance(r_author, dict) else str(r_author or "")
        r_bot = (
            (r_author.get("__typename") == "Bot" if isinstance(r_author, dict) else False)
            or r_login.lower().endswith("[bot]")
        )
        r_commit = (r.get("commit") or {}).get("oid") or r.get("commit_oid") or ""
        r_time = parse_time(r["submittedAt"]) if r.get("submittedAt") else None
        reviews.append(
            Review(
                state=str(r.get("state") or ""),
                author=r_login,
                bot=r_bot,
                author_association=str(r.get("authorAssociation") or "NONE"),
                commit_oid=str(r_commit),
                body=str(r.get("body") or ""),
                submitted_at=r_time,
                tier=r.get("tier"),
            )
        )

    return PR(
        number=node["number"],
        node_id=node["id"],
        title=node["title"],
        head=node["headRefOid"],
        base=node.get("baseRefOid") or "",
        head_ref=node.get("headRefName") or "",
        merge_state=node["mergeStateStatus"],
        rollup=rollup,
        head_time=head_time,
        draft=node["isDraft"],
        fork=node["isCrossRepository"],
        author=(node.get("author") or {}).get("login", ""),
        bot=(node.get("author") or {}).get("__typename") == "Bot",
        author_association=node.get("authorAssociation") or "NONE",
        labels={label["name"] for label in (node.get("labels") or {}).get("nodes", [])},
        body=node.get("body") or "",
        review_decision=node.get("reviewDecision"),
        open_threads=sum(1 for t in thread_nodes if not t["isResolved"] and not t["isOutdated"]),
        threads_truncated=threads_truncated,
        ready_at=max(ready_times) if ready_times else None,
        queue_ok=queue_ok,
        queue_running=queue_running,
        review_running=review_running,
        review_started_at=review_started_at,
        rebase_requested=max(requested) if requested else None,
        # Any Dependabot refusal counts, not just one newer than the last request:
        # the gate posts one rebase request per run, so a refusal that answered an
        # earlier request is always older than the newest one (#947).
        rebase_refused=bool(refused),
        additions=int(node.get("additions") or 0),
        deletions=int(node.get("deletions") or 0),
        changed_files=int(node.get("changedFiles") or len(files)),
        files=files,
        files_truncated=files_truncated,
        added_files=added_files,
        reviews=reviews,
        comments=list(comments),
        gitguardian_runs=tuple(gitguardian_followup.failed_check_runs(contexts)),
    )


def classify_for_gate(
    pr: PR,
    owner: str = "",
    trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
    history: list[dict[str, Any]] | None = None,
) -> pr_review.Classification:
    return pr_review.classify_pr(
        number=pr.number,
        title=pr.title,
        body=pr.body,
        author=pr.author,
        bot=pr.bot,
        author_association=pr.author_association,
        draft=pr.draft,
        fork=pr.fork,
        head_sha=pr.head,
        labels=pr.labels,
        files=pr.files,
        additions=pr.additions,
        deletions=pr.deletions,
        changed_files=pr.changed_files or len(pr.files),
        files_truncated=pr.files_truncated,
        rollup=pr.rollup,
        owner=owner,
        trusted_bots=trusted_bots,
        history=history,
    )


def parse_risk_bypass(value: str | None, today: date | None = None) -> tuple[str, date] | None:
    """Parse ``RISK_BYPASS`` as ``<severity>;<until-date>`` (ADR 0012, #949).

    Returns ``(severity, until)`` while active: severity is a blast-radius ceiling
    from ``pr_review.SEVERITY_RANK`` and ``until`` an ISO date (``YYYY-MM-DD``) of
    today (UTC) or later. Unset, malformed, or past values are inactive.
    """
    text = (value or "").strip()
    severity, sep, until_text = text.partition(";")
    severity = severity.strip().lower()
    until_text = until_text.strip()
    if not sep or severity not in pr_review.SEVERITY_RANK or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", until_text):
        return None
    try:
        until = date.fromisoformat(until_text)
    except ValueError:
        return None
    if until < (today or datetime.now(timezone.utc).date()):
        return None
    return severity, until


def kept_holds(pr: PR) -> list[str]:
    """The holds ADR 0012 keeps that this PR hits; the bypass never lifts them."""
    files = pr.files or []
    kept: list[str] = []
    if pr.files_truncated:
        kept.append("files-truncated")
    for name, paths in KEPT_HOLD_PATHS.items():
        if any(f == p or f.startswith(p) for f in files for p in paths):
            kept.append(name)
    if "secrets" not in kept and any(Path(f).name == ".env" or Path(f).name.startswith(".env.") for f in files):
        kept.append("secrets")
    if any(f.startswith(SPEC_CONCEPT_PATHS) for f in pr.added_files or []):
        kept.append("spec-concept")
    return kept


def owner_merge(
    pr: PR,
    owner: str = "",
    trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
    history: list[dict[str, Any]] | None = None,
    bypass_ceiling: str | None = None,
) -> tuple[list[str], list[str]]:
    """(reasons, lifted) for the owner-merge rules the PR matches (#625).

    Non-empty ``reasons`` means ``owner merge``: the gate never merges the PR. While the
    ADR 0012 switch is active with ceiling ``bypass_ceiling``, rules whose severity is
    at or below it do not block; ``lifted`` names them for the audit. Kept holds block
    every ceiling below ``all``, which accepts everything (#949).
    """
    rules = classify_for_gate(pr, owner=owner, trusted_bots=trusted_bots, history=history).owner_merge
    if not rules:
        return [], []
    kept = kept_holds(pr)
    ceiling = pr_review.SEVERITY_RANK.get(bypass_ceiling or "")
    if ceiling is None:
        return [f"{rule.id} ({rule.reason})" for rule in rules], []
    holding = [rule for rule in rules if pr_review.SEVERITY_RANK[rule.severity] > ceiling]
    if not holding and (ceiling == pr_review.SEVERITY_RANK["all"] or not kept):
        return [], [rule.id for rule in rules]
    reasons = [f"{rule.id} ({rule.reason})" for rule in holding or rules]
    if kept:
        reasons.append(f"{RISK_BYPASS_VAR}={bypass_ceiling} does not lift kept hold(s): {', '.join(kept)}")
    return reasons, []


def bypassed_holds(
    pr: PR,
    bypass_ceiling: str | None,
    owner: str = "",
    trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
    history: list[dict[str, Any]] | None = None,
) -> list[str]:
    """Names of the owner-merge rules the active switch lifts for this PR, else []."""
    if not bypass_ceiling:
        return []
    return owner_merge(pr, owner=owner, trusted_bots=trusted_bots, history=history, bypass_ceiling=bypass_ceiling)[1]


def trust_blocker(pr: PR, owner: str = "", trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS) -> str | None:
    """Why the PR is not a gate candidate (fork or untrusted author), or None."""
    if pr.fork:
        return "fork PRs are not eligible"
    if not is_trusted_author(pr, owner=owner, trusted_bots=trusted_bots):
        role = "bot" if pr.bot else f"association {pr.author_association}"
        return f"author {pr.author or 'unknown'} ({role}) is not trusted for auto-merge"
    return None


def structural_blocker(
    pr: PR,
    owner: str = "",
    trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
) -> str | None:
    """Return hard non-review blockers for a candidate PR, or None."""
    if pr.draft:
        return "draft"
    trust = trust_blocker(pr, owner=owner, trusted_bots=trusted_bots)
    if trust:
        return trust
    if INCOMPLETE_RUN.search(pr.body):
        return "agent run did not finish; the patch may be partial (remove the agent-run: incomplete marker once complete)"
    if pr.merge_state == "DIRTY":
        return f"conflicts with {BASE}"
    if pr.review_decision == "CHANGES_REQUESTED":
        return "changes requested"
    if pr.open_threads:
        return f"{pr.open_threads} unresolved review thread(s)"
    if pr.threads_truncated:
        return "review threads truncated (>100); resolve or inspect manually"
    if pr.rollup == "FAILURE":
        return "a check failed on the head commit"
    return None


def review_blocker(
    pr: PR,
    owner: str = "",
    trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
    history: list[dict[str, Any]] | None = None,
) -> str | None:
    """Return the missing or insufficient review attestation reason (auto review mode), or None."""
    effective_history = history if history is not None else pr_review.load_history()
    classification = classify_for_gate(pr, owner=owner, trusted_bots=trusted_bots, history=effective_history)
    ok, reason = pr_review.evaluate_review_attestation(
        pr_number=pr.number,
        head_sha=pr.head,
        required_tier=classification.required_tier,
        escalated=classification.escalated,
        escalation_reasons=classification.escalation_reasons,
        reviews=pr.reviews,
        comments=pr.comments,
        history=effective_history,
        pr_author=pr.author,
        owner=owner,
        trusted_bots=trusted_bots,
        current_patch_id=pr.patch_id,
    )
    return None if ok else reason


def quota_skipped_review(pr: PR, owner: str = "", trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
                         history: list[dict[str, Any]] | None = None) -> bool:
    """Whether the current head has a trusted quota-skipped review attestation."""
    reason = review_blocker(pr, owner=owner, trusted_bots=trusted_bots, history=history)
    return bool(reason and reason.startswith(
        f"review skipped at {pr.head[:7]} ({pr_review.QUOTA_REASON})"
    ))


def quota_review_retry(
    pr: PR,
    *,
    owner: str = "",
    trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
    history: list[dict[str, Any]] | None = None,
    now: datetime | None = None,
    capacity: tuple[bool, str] | None = None,
) -> str | None:
    """Return ``request``, a waiting note, or None when this PR is not a quota retry."""
    if pr.draft or pr.fork or pr.review_running:
        return None
    if not quota_skipped_review(pr, owner=owner, trusted_bots=trusted_bots, history=history):
        return None
    ready, detail = capacity if capacity is not None else pr_review.review_route_has_capacity()
    if not ready:
        return f"waiting on quota-skipped review ({detail})"
    if detail.startswith("headroom ") or detail.startswith("fallback provider "):
        return "request"
    reset = pr_review.quota_skip_resets_at(pr.reviews, pr.comments, pr.head)
    moment = now or datetime.now(timezone.utc)
    if reset is not None and reset > moment:
        return f"waiting on quota-skipped review (until {reset.isoformat()})"
    return "request"


def auto_merge_state(value: str | None, bypass_active: bool = False) -> str:
    """Resolve ``AUTO_MERGE`` to ``on``, ``off`` or ``defaulted-on`` (#921).

    Unset or empty reads as unset (the workflow passes an unset repository
    variable as an empty environment value) and defaults on while ``RISK_BYPASS``
    is active; ``false`` (any case) is the explicit emergency pause and always off.
    Every other value is on. It mirrors the workflow expression
    ``vars.AUTO_MERGE != '' && vars.AUTO_MERGE != 'false'``, whose string comparison
    ignores case, so values are not trimmed.
    """
    text = (value or "").lower()
    if text == "false":
        return "off"
    if not text:
        return "defaulted-on" if bypass_active else "off"
    return "on"


def agent_review_state(value: str | None) -> str:
    """Resolve ``AGENT_REVIEW`` to ``on`` or ``off`` (#921).

    Unset, empty or ``false`` (any case) is off: no automatic reviews and no
    merge-gate attestation requirement. Every other value is on. It mirrors
    ``vars.AGENT_REVIEW != '' && vars.AGENT_REVIEW != 'false'``.
    """
    return "off" if (value or "").lower() in {"", "false"} else "on"


def agent_review_pin(value: str | None) -> dict[str, Any]:
    """Resolve the harness pin carried by ``AGENT_REVIEW`` (#945).

    Delegates to the one shared parser in ``scripts/agents/harness_usage.py``:
    a registered harness name pins the review route (with fallback on window
    exhaustion), any other non-``false`` value is auto, and an unknown name
    fails closed to auto with a warning.
    """
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "agents"))
    import harness_usage as hu  # noqa: E402

    return hu.agent_review_pin(value)


def _validate_batch_members(
    manifest: merge_batch.BatchManifest,
    prs_by_num: dict[int, PR],
    *,
    owner: str,
    trusted_bots: frozenset[str],
    history: list[dict[str, Any]],
    require_attestation: bool,
    bypass_ceiling: str | None,
) -> list[str]:
    """Verify every constituent PR in a batch manifest is still open, unchanged, and eligible."""
    problems: list[str] = []
    for member in manifest.members:
        pr = prs_by_num.get(member.number)
        if pr is None:
            problems.append(f"#{member.number} is no longer open")
            continue
        if pr.draft:
            problems.append(f"#{member.number} converted to draft")
            continue
        if pr.head != member.head:
            problems.append(f"#{member.number} head moved ({member.head[:7]} -> {pr.head[:7]})")
            continue
        hard = structural_blocker(pr, owner=owner, trusted_bots=trusted_bots)
        if hard:
            problems.append(f"#{member.number} blocked ({hard})")
            continue
        owner_reasons, _ = owner_merge(
            pr,
            owner=owner,
            trusted_bots=trusted_bots,
            history=history,
            bypass_ceiling=bypass_ceiling,
        )
        if owner_reasons:
            problems.append(f"#{member.number} now requires owner merge ({'; '.join(owner_reasons)})")
            continue
        if require_attestation:
            rev = review_blocker(pr, owner=owner, trusted_bots=trusted_bots, history=history)
            if rev:
                problems.append(f"#{member.number} review blocker ({rev})")
    return problems


def _active_batch_member_numbers(
    prs: list[PR],
    *,
    owner: str = "",
    batch_bots: frozenset[str] = frozenset({"github-actions"}),
) -> set[int]:
    """PR numbers currently included in a trusted open `integration/batch-*` PR."""
    members: set[int] = set()
    for pr in prs:
        if pr.draft or not merge_batch.is_batch_branch(pr.head_ref):
            continue
        if not merge_batch.is_batch_pr_author(
            pr.author, bot=pr.bot, fork=pr.fork, owner=owner, batch_bots=batch_bots
        ):
            continue
        manifest = merge_batch.parse_manifest(pr.body)
        if manifest:
            members.update(manifest.member_numbers)
    return members


def plan(
    prs: list[PR],
    now: datetime,
    owner: str = "",
    trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
    history: list[dict[str, Any]] | None = None,
    auto_merge: bool = True,
    require_attestation: bool = True,
    bypass_ceiling: str | None = None,
    batch_size: int = 0,
    failed_batches: list[merge_batch.FailedBatch] | tuple[merge_batch.FailedBatch, ...] = (),
    batch_bots: frozenset[str] | None = None,
) -> Plan:
    """Choose the next safe step for the queue. Pure; see ADR 0006.

    The defaults keep the pre-#921 behavior (the gate integrates and requires an
    attestation); ``main`` passes the env-resolved switches instead. When
    ``batch_size >= 2`` and multiple ready ``BEHIND`` PRs are queued, stacks up
    to ``batch_size`` PRs onto one ``integration/batch-*`` PR so CI runs once.
    """
    actions: list[tuple[str, Any]] = []
    report: list[tuple[int, str, str]] = []
    queue: list[PR] = []
    review_in_flight: list[PR] = []
    # Owner-merge PRs that join the queue for rebases only, with their matched rules.
    owner_held: dict[int, str] = {}
    effective_history = history if history is not None else pr_review.load_history()
    effective_batch_bots = batch_bots if batch_bots is not None else batch_bot_set()
    sorted_prs = sorted(prs, key=lambda p: p.number)
    prs_by_num = {p.number: p for p in sorted_prs}

    active_batches: list[tuple[PR, merge_batch.BatchManifest]] = []
    normal_prs: list[PR] = []
    for pr in sorted_prs:
        if merge_batch.is_batch_branch(pr.head_ref):
            if pr.draft:
                continue
            if not auto_merge:
                report.append((pr.number, "paused", f"{AUTO_MERGE_VAR} is off; the owner merges directly"))
                continue
            if not merge_batch.is_batch_pr_author(
                pr.author, bot=pr.bot, fork=pr.fork, owner=owner, batch_bots=effective_batch_bots
            ):
                report.append((pr.number, "untrusted", "integration batch branch opened by untrusted actor"))
                continue
            manifest = merge_batch.parse_manifest(pr.body)
            if manifest is None:
                report.append((pr.number, "blocked", "integration batch PR missing valid merge-batch manifest"))
                continue
            active_batches.append((pr, manifest))
        else:
            normal_prs.append(pr)

    if active_batches:
        batch_pr, manifest = active_batches[0]
        for dup_pr, _dup_manifest in active_batches[1:]:
            reason = f"superseded by active batch PR #{batch_pr.number}"
            actions.append(("close_batch", (dup_pr, reason)))
            report.append((dup_pr.number, "close batch", reason))

        member_nums = set(manifest.member_numbers)
        member_list_text = ", ".join(f"#{n}" for n in manifest.member_numbers)
        invalid_reasons = _validate_batch_members(
            manifest,
            prs_by_num,
            owner=owner,
            trusted_bots=trusted_bots,
            history=effective_history,
            require_attestation=require_attestation,
            bypass_ceiling=bypass_ceiling,
        )
        if invalid_reasons:
            reason = "; ".join(invalid_reasons)
            actions.append(("close_batch", (batch_pr, reason)))
            report.append((batch_pr.number, "close batch", reason))
        elif batch_pr.merge_state == "DIRTY":
            reason = f"conflicts with {BASE}"
            actions.append(("close_batch", (batch_pr, reason)))
            report.append((batch_pr.number, "close batch", reason))
        elif batch_pr.rollup == "FAILURE":
            reason = f"batch CI failed for {member_list_text}; bisecting or falling back"
            actions.append(("fail_batch", (batch_pr, reason)))
            report.append((batch_pr.number, "fail batch", reason))
        elif batch_pr.merge_state in {"CLEAN", "HAS_HOOKS", "UNSTABLE"} and batch_pr.rollup == "SUCCESS" and batch_pr.queue_ok:
            actions.append(("merge_batch", batch_pr))
            report.append((batch_pr.number, "merge batch", f"all checks green at {batch_pr.head[:7]} for {member_list_text}"))
        elif batch_pr.merge_state == "BEHIND" and batch_pr.rollup == "SUCCESS" and batch_pr.queue_ok:
            actions.append(("rebase_batch", batch_pr))
            report.append((batch_pr.number, "rebase batch", f"green at {batch_pr.head[:7]} but behind {BASE}; rebasing"))
        elif batch_pr.merge_state == "UNKNOWN":
            report.append((batch_pr.number, "unknown", "GitHub is computing mergeability for batch PR"))
        elif (batch_pr.queue_running or batch_pr.rollup in {None, "PENDING"}) and now - batch_pr.activity_at < STALL_AFTER:
            report.append((batch_pr.number, "in flight", f"batch CI running for {member_list_text}"))
        elif not batch_pr.queue_ok and now - batch_pr.activity_at < QUEUE_START_GRACE:
            report.append((batch_pr.number, "in flight", "waiting for batch queue checks to start"))
        else:
            reason = f"batch stalled or behind {BASE} without green CI (merge state {batch_pr.merge_state}, checks {batch_pr.rollup})"
            actions.append(("close_batch", (batch_pr, reason)))
            report.append((batch_pr.number, "close batch", reason))

        for pr in normal_prs:
            if pr.draft:
                continue
            if pr.number in member_nums:
                report.append((pr.number, "batched", f"included in batch PR #{batch_pr.number}"))
            else:
                report.append((pr.number, "queued", f"waits for active batch PR #{batch_pr.number}"))
        return Plan(actions, report)

    for pr in normal_prs:
        if pr.draft:
            continue
        if not auto_merge:
            report.append((pr.number, "paused", f"{AUTO_MERGE_VAR} is off; the owner merges directly"))
            continue
        trust = trust_blocker(pr, owner=owner, trusted_bots=trusted_bots)
        if trust:
            report.append((pr.number, "untrusted", trust))
            continue
        owner_reasons, _ = owner_merge(pr, owner=owner, trusted_bots=trusted_bots, history=effective_history,
                                       bypass_ceiling=bypass_ceiling)
        hard = structural_blocker(pr, owner=owner, trusted_bots=trusted_bots)
        if owner_reasons:
            # The gate never merges an owner-merge PR, but as the backup integrator it keeps
            # it rebased and validated and names what is left (owner decision 2026-12-08).
            rules = "; ".join(owner_reasons)
            owner_held[pr.number] = rules
            if hard:
                reasons = [hard]
                if pr.open_threads and "unresolved review thread" not in hard:
                    reasons.append(f"{pr.open_threads} unresolved review thread(s)")
                report.append((pr.number, "owner merge", f"{rules}; remaining: {'; '.join(reasons)}"))
            elif require_attestation and pr.review_running and now - (pr.review_started_at or pr.activity_at) < STALL_AFTER:
                review_in_flight.append(pr)
                report.append((pr.number, "owner merge", f"{rules}; remaining: Agent review running"))
            else:
                queue.append(pr)
            continue

        if hard:
            reasons = [hard]
            # Report all independently actionable safeguards. This prevents a green
            # Validation result from hiding thread or review blockers.
            if pr.open_threads and "unresolved review thread" not in hard:
                reasons.append(f"{pr.open_threads} unresolved review thread(s)")
            if pr.threads_truncated and "review threads truncated" not in hard:
                reasons.append("review threads truncated (>100); resolve or inspect manually")
            if require_attestation:
                rev = review_blocker(pr, owner=owner, trusted_bots=trusted_bots, history=effective_history)
                if rev:
                    reasons.append(rev)
            report.append((pr.number, "blocked", "; ".join(reasons)))
            continue
        if require_attestation:
            rev = review_blocker(pr, owner=owner, trusted_bots=trusted_bots, history=effective_history)
            review_activity_at = pr.review_started_at if pr.review_started_at is not None else pr.activity_at
            # A requested review is waited for, so a rebase or merge never cancels it.
            if pr.review_running and now - review_activity_at < STALL_AFTER:
                review_in_flight.append(pr)
                report.append((pr.number, "in flight", f"Agent review running ({rev})" if rev else "Agent review running"))
                continue
            if rev:
                report.append((pr.number, "blocked", rev))
                continue
        queue.append(pr)

    # UNSTABLE only reflects non-required checks; the gate's own rollup and queue Validation must be green.
    # BEHIND is mergeable when CI on the head is green and there are no conflicts (DIRTY): `gh pr merge
    # --rebase` rebases onto the base at merge time, so the gate does not update the branch and re-run checks.
    def _green(p: PR) -> bool:
        return p.merge_state in {"CLEAN", "HAS_HOOKS", "UNSTABLE", "BEHIND"} and p.rollup == "SUCCESS" and p.queue_ok

    def _row(p: PR, state: str, detail: str) -> tuple[int, str, str]:
        if p.number in owner_held:
            return (p.number, "owner merge", f"{owner_held[p.number]}; remaining: {detail}")
        return (p.number, state, detail)

    ready = [p for p in queue if _green(p) and p.number not in owner_held]
    # A merge moves develop and forces other in-scope PRs to restart checks. Hold
    # an in-scope ready PR only behind older up-to-date PRs that are still
    # validating, so older ready PRs are never blocked by newer ones.
    validating = [
        p for p in queue
        if p.number not in owner_held
        and p.merge_state in {"CLEAN", "HAS_HOOKS", "UNSTABLE", "BLOCKED"}
        and p.rollup in {None, "PENDING"} and now - p.head_time < STALL_AFTER
    ]
    # Out-of-scope merges (docs, agent files) leave running checks valid: the
    # rebased head reuses them (scripts/ci/already_tested.sh), so only in-scope PRs wait.
    def _blocking_validating(p: PR) -> list[PR]:
        if not p.moves_scope:
            return []
        return [v for v in validating if v.number < p.number]

    free = [p for p in ready if not _blocking_validating(p)]
    if ready and not free:
        for pr in validating:
            report.append((pr.number, "in flight", "checks running; in-scope merges are held"))
        for pr in ready:
            holder = _blocking_validating(pr)[0]
            report.append((pr.number, "queued", f"held until #{holder.number} finishes checks"))
        report.extend(_row(p, "", "waits for the in-scope merges") for p in queue if p.number in owner_held)
        return Plan(actions, report)
    ready = free
    if ready:
        fallback_note = ""
        if batch_size >= 2:
            up_to_date = [p for p in ready if p.merge_state != "BEHIND"]
            if up_to_date:
                # Merge already up-to-date ready PRs immediately (zero extra CI wait),
                # then batch any remaining BEHIND PRs on the next loop iteration.
                pr = up_to_date[0]
            else:
                behind_batchable = [
                    p for p in ready if p.head_ref not in merge_batch.EXCLUDED_HEAD_REFS
                ]
                if len(behind_batchable) >= 2:
                    candidates, batch_note = merge_batch.select_batch_candidates(
                        behind_batchable, batch_size, failed_batches
                    )
                    if len(candidates) >= 2:
                        candidate_nums = {c.number for c in candidates}
                        actions.append(("create_batch", candidates))
                        for c in candidates:
                            report.append((c.number, "batch", batch_note))
                        for other in queue:
                            if other.number not in candidate_nums:
                                report.append(_row(other, "queued", "waits for the batch in progress"))
                        return Plan(actions, report)
                    fallback_note = batch_note
                pr = ready[0]
        else:
            pr = ready[0]

        detail = f"all checks green at {pr.head[:7]}"
        if pr.merge_state == "BEHIND":
            detail = f"{detail} (behind {BASE}; rebase-merge)"
        if fallback_note:
            detail = f"{detail}; {fallback_note}"
        lifted = bypassed_holds(pr, bypass_ceiling, owner=owner, trusted_bots=trusted_bots, history=effective_history)
        if lifted:
            detail = f"{detail}; {RISK_BYPASS_VAR} lifts {', '.join(lifted)}"
        actions.append(("merge", pr))
        report.append((pr.number, "merge", detail))
        for other in queue:
            if other is not pr:
                report.append(_row(other, "queued", "waits for the merge in progress"))
        return Plan(actions, report)

    for pr in queue:
        activity_at = pr.activity_at
        if pr.merge_state == "BEHIND":
            # Green BEHIND normal PRs already merged above. Owner-merge green BEHIND is ready for the owner
            # (rebase-and-merge). Non-green BEHIND requires a rebase before it can become green-and-mergeable,
            # but rebasing is not the gate's fix for a red or unfinished head — leave it to the author.
            if pr.number in owner_held and _green(pr):
                report.append((pr.number, "owner merge",
                               f"{owner_held[pr.number]}; ready at {pr.head[:7]}: the owner merges directly"))
            elif (pr.queue_running or pr.rollup in {None, "PENDING"}) and now - activity_at < STALL_AFTER:
                report.append(_row(pr, "in flight", "checks running"))
            else:
                detail = (
                    f"behind {BASE} without green CI; rebase is required but is not a gate fix "
                    f"(checks {pr.rollup})"
                )
                report.append(_row(pr, "blocked", detail))
        elif pr.merge_state == "UNKNOWN":
            report.append(_row(pr, "unknown", "GitHub is computing mergeability"))
        elif (pr.queue_running or pr.rollup in {None, "PENDING"}) and now - activity_at < STALL_AFTER:
            report.append(_row(pr, "in flight", "checks running"))
        elif not pr.queue_ok and now - activity_at < QUEUE_START_GRACE:
            report.append(_row(pr, "in flight", "waiting for queue checks to start"))
        elif not pr.queue_ok:
            report.append(_row(pr, "blocked", f"queue checks ({QUEUE_CHECK}) did not run on this head"))
        elif pr.number in owner_held and _green(pr):
            report.append((pr.number, "owner merge", f"{owner_held[pr.number]}; ready at {pr.head[:7]}: the owner merges directly"))
        else:
            report.append(_row(pr, "blocked", f"merge state {pr.merge_state}, checks {pr.rollup}"))
    return Plan(actions, report)


def needs_patch_id(pr: PR) -> bool:
    """True when a candidate PR has an approved attestation carrying patch_id on an older head."""
    if pr.draft or pr.fork:
        return False
    for item in (*pr.reviews, *pr.comments):
        body = item.get("body", "") if isinstance(item, dict) else getattr(item, "body", "")
        att = pr_review.parse_attestation(str(body or ""))
        if not att:
            continue
        if (
            att.get("head_sha") != pr.head
            and att.get("patch_id")
            and str(att.get("status") or "").lower() == "approved"
        ):
            return True
    return False


def train_depth_for(raw: str | None, moment: datetime | None = None) -> int:
    """MERGE_TRAIN_DEPTH: an integer pins the depth; unset or ``explore`` follows the
    exploration schedule in `.agents/tuning.json` so the audit can compare depths."""
    if (raw or "").strip().lower() not in tuning.EXPLORE:
        return resolve_train_depth(raw)
    try:
        knob = tuning.knobs()["merge-train-depth"]
    except (OSError, KeyError, ValueError):
        return DEFAULT_TRAIN_DEPTH
    value, _ = tuning.resolve(knob, raw, moment or datetime.now(timezone.utc))
    print(f"Merge-train depth {value} (exploring {knob['arms']}; set MERGE_TRAIN_DEPTH to pin).")
    return resolve_train_depth(value)


def resolve_train_depth(raw: str | int | None) -> int:
    """Resolve speculative merge-train depth (0 disables; clamped to MAX_TRAIN_DEPTH)."""
    if raw is None:
        return DEFAULT_TRAIN_DEPTH
    if isinstance(raw, int) and not isinstance(raw, bool):
        return max(0, min(MAX_TRAIN_DEPTH, raw))
    text = str(raw).strip()
    if not text:
        return DEFAULT_TRAIN_DEPTH
    try:
        value = int(text)
    except ValueError:
        return 0
    return max(0, min(MAX_TRAIN_DEPTH, value))


def plan_train(
    prs: list[PR],
    existing_train_refs: list[str] | tuple[str, ...] | set[str],
    depth: int = DEFAULT_TRAIN_DEPTH,
    owner: str = "",
    trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
    history: list[dict[str, Any]] | None = None,
    auto_merge: bool = True,
    bypass_ceiling: str | None = None,
    require_attestation: bool = True,
    batch_bots: frozenset[str] | None = None,
) -> TrainPlan:
    """Plan speculative merge-train refs for queued PRs and stale refs to delete.

    Slot 0 is the head of the queue (validated directly on its PR branch, so
    ``push=False``, though an existing train ref for slot 0 is retained while
    the PR stays open so its rebased PR run can reuse that tree). Slots
    ``1..depth`` are replayed linearly on top of ``develop`` and pushed when
    their combined tree changes. ``AUTO_MERGE`` off merges nothing, so it keeps no train.
    """
    managed_refs = sorted({ref for ref in existing_train_refs if ref.startswith(TRAIN_PREFIX)})
    effective_depth = resolve_train_depth(depth)
    if effective_depth <= 0 or not auto_merge:
        return TrainPlan(slots=[], delete_refs=managed_refs)

    effective_history = history if history is not None else pr_review.load_history()
    effective_batch_bots = batch_bots if batch_bots is not None else batch_bot_set()
    batched_members = _active_batch_member_numbers(prs, owner=owner, batch_bots=effective_batch_bots)
    eligible: list[PR] = []
    for pr in sorted(prs, key=lambda p: p.number):
        if pr.draft or pr.merge_state == "UNKNOWN":
            continue
        if merge_batch.is_batch_branch(pr.head_ref) or pr.number in batched_members:
            continue
        if structural_blocker(pr, owner=owner, trusted_bots=trusted_bots):
            continue
        if owner_merge(pr, owner=owner, trusted_bots=trusted_bots, history=effective_history,
                       bypass_ceiling=bypass_ceiling)[0]:
            continue
        if require_attestation and review_blocker(pr, owner=owner, trusted_bots=trusted_bots, history=effective_history):
            continue
        eligible.append(pr)

    chosen = eligible[: effective_depth + 1]
    slots = [
        TrainSlot(pr=pr, branch=f"{TRAIN_PREFIX}{pr.number}", push=(idx >= 1))
        for idx, pr in enumerate(chosen)
    ]
    keep_refs = {slot.branch for slot in slots}
    delete_refs = [ref for ref in managed_refs if ref not in keep_refs]
    return TrainPlan(slots=slots, delete_refs=delete_refs)


class GitHub:
    def __init__(self, repo: str, apply: bool):
        self.owner, self.name = repo.split("/", 1)
        self.repo = repo
        self.apply = apply

    def run(self, *args: str, stdin: str | None = None) -> str:
        result = subprocess.run(["gh", *args], input=stdin, capture_output=True, text=True)
        if result.returncode != 0:
            raise RuntimeError(f"gh {args[0]} failed: {result.stderr.strip()}")
        return result.stdout

    def prs(self) -> list[PR]:
        nodes: list[dict[str, Any]] = []
        cursor: str | None = None
        while True:
            args = ["api", "graphql", "-f", f"query={QUERY}", "-F", f"owner={self.owner}", "-F", f"name={self.name}"]
            if cursor:
                args += ["-F", f"cursor={cursor}"]
            page = json.loads(self.run(*args))["data"]["repository"]["pullRequests"]
            nodes += page["nodes"]
            if not page["pageInfo"]["hasNextPage"]:
                return [from_node(node) for node in nodes]
            cursor = page["pageInfo"]["endCursor"]

    def train_refs(self) -> list[str]:
        """List existing merge-train/pr-* branch names on the repository."""
        try:
            items = json.loads(self.run("api", f"repos/{self.repo}/git/matching-refs/heads/merge-train/"))
        except RuntimeError:
            return []
        if not isinstance(items, list):
            return []
        refs: list[str] = []
        for item in items:
            if not isinstance(item, dict):
                continue
            ref = str(item.get("ref") or "")
            prefix = "refs/heads/"
            if ref.startswith(prefix):
                branch = ref[len(prefix):]
                if branch.startswith(TRAIN_PREFIX):
                    refs.append(branch)
        return sorted(set(refs))

    def request_review(self, pr: PR) -> str:
        """Dispatch the existing adaptive review workflow for a quota-paused head."""
        if not self.apply:
            return "review re-run dry run"
        self.run("workflow", "run", "agent-ops.yml", "--repo", self.repo, "--ref", BASE,
                 "-f", "operation=review", "-f", f"pr={pr.number}")
        return "requested adaptive review re-run"

    def train_ref_states(self) -> dict[str, TrainRefState]:
        """Fetch existing merge-train/pr-* refs with their tip tree OID and check rollup."""
        try:
            data = json.loads(
                self.run(
                    "api", "graphql",
                    "-f", f"query={TRAIN_REFS_QUERY}",
                    "-F", f"owner={self.owner}",
                    "-F", f"name={self.name}",
                )
            )
            nodes = ((data["data"]["repository"].get("refs") or {}).get("nodes") or [])
        except (RuntimeError, KeyError, TypeError, json.JSONDecodeError):
            return {ref: TrainRefState(branch=ref) for ref in self.train_refs()}

        states: dict[str, TrainRefState] = {}
        for node in nodes:
            if not isinstance(node, dict):
                continue
            raw_name = str(node.get("name") or "")
            raw_prefix = str(node.get("prefix") or "refs/heads/merge-train/")
            if raw_name.startswith(TRAIN_PREFIX):
                branch = raw_name
            else:
                full_ref = f"{raw_prefix}{raw_name}"
                branch = full_ref[len("refs/heads/"):] if full_ref.startswith("refs/heads/") else raw_name
            if not branch.startswith(TRAIN_PREFIX):
                continue
            target = node.get("target") or {}
            tree_oid = str((target.get("tree") or {}).get("oid") or "")
            contexts = (((target.get("statusCheckRollup") or {}).get("contexts") or {}).get("nodes") or [])
            states[branch] = TrainRefState(
                branch=branch,
                tree_oid=tree_oid,
                rollup=rollup_state(contexts),
            )
        return states

    def sync_train(
        self,
        train_plan: TrainPlan,
        remote_url: str | None = None,
        token: str | None = None,
        failed_train_trees: dict[str, str] | None = None,
    ) -> list[str]:
        """Linearly replay speculative train slots onto develop and sync train refs."""
        push_slots = [slot for slot in train_plan.slots if slot.push]
        if not push_slots and not train_plan.delete_refs:
            return []
        if not self.apply:
            notes = [
                f"train #{slot.pr.number}: would sync {slot.branch} (dry run)"
                + (" [currently failing]" if failed_train_trees and slot.branch in failed_train_trees else "")
                for slot in push_slots
            ]
            notes += [f"train cleanup: would delete {ref} (dry run)" for ref in train_plan.delete_refs]
            return notes

        url = remote_url or f"https://github.com/{self.repo}.git"
        auth_args: list[str] = []
        if url.startswith("https://"):
            effective_token = token if token is not None else os.environ.get("GH_TOKEN", "")
            if effective_token:
                basic = base64.b64encode(f"x-access-token:{effective_token}".encode("utf-8")).decode("ascii")
                auth_args = ["-c", f"http.https://github.com/.extraheader=AUTHORIZATION: basic {basic}"]

        def _git(cwd: Path, *git_args: str, network: bool = False, check: bool = True) -> subprocess.CompletedProcess[str]:
            cmd = ["git", *(auth_args if network else []), *git_args]
            proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
            if check and proc.returncode != 0:
                sub = git_args[0] if git_args else "git"
                raise RuntimeError(f"git {sub} failed: {proc.stderr.strip()}")
            return proc

        notes: list[str] = []
        refs_to_delete: set[str] = set(train_plan.delete_refs)

        with tempfile.TemporaryDirectory(prefix="merge-train-") as tmp:
            work = Path(tmp)
            _git(work, "init", "-q")
            _git(work, "config", "user.name", "merge-gate[bot]")
            _git(work, "config", "user.email", "merge-gate[bot]@users.noreply.github.com")
            _git(work, "remote", "add", "origin", url)

            if push_slots:
                _git(work, "fetch", "--no-tags", "origin", f"refs/heads/{BASE}:refs/remotes/origin/{BASE}", network=True)
                train_tip = _git(work, "rev-parse", f"refs/remotes/origin/{BASE}").stdout.strip()

                existing_trees: dict[str, str] = {}
                for slot in push_slots:
                    fetched = _git(
                        work,
                        "fetch",
                        "--no-tags",
                        "--depth=1",
                        "origin",
                        f"refs/heads/{slot.branch}:refs/remotes/origin/{slot.branch}",
                        network=True,
                        check=False,
                    )
                    if fetched.returncode == 0:
                        tree_proc = _git(work, "rev-parse", f"refs/remotes/origin/{slot.branch}^{{tree}}", check=False)
                        if tree_proc.returncode == 0:
                            existing_trees[slot.branch] = tree_proc.stdout.strip()

                for slot in train_plan.slots:
                    pr_ref = f"refs/remotes/origin/pr-{slot.pr.number}"
                    fetched_pr = _git(
                        work,
                        "fetch",
                        "--no-tags",
                        "origin",
                        f"refs/pull/{slot.pr.number}/head:{pr_ref}",
                        network=True,
                        check=False,
                    )
                    if fetched_pr.returncode != 0:
                        notes.append(f"train #{slot.pr.number}: skipped (could not fetch PR ref)")
                        if slot.branch in existing_trees:
                            refs_to_delete.add(slot.branch)
                        continue
                    fetched_head = _git(work, "rev-parse", pr_ref).stdout.strip()
                    if fetched_head != slot.pr.head:
                        notes.append(f"train #{slot.pr.number}: skipped (head moved from {slot.pr.head[:7]} to {fetched_head[:7]})")
                        continue
                    mb_proc = _git(work, "merge-base", f"refs/remotes/origin/{BASE}", fetched_head, check=False)
                    if mb_proc.returncode != 0:
                        notes.append(f"train #{slot.pr.number}: skipped (no merge-base with {BASE})")
                        if slot.branch in existing_trees:
                            refs_to_delete.add(slot.branch)
                        continue
                    merge_base = mb_proc.stdout.strip()
                    merges_out = _git(work, "rev-list", "--merges", f"{merge_base}..{fetched_head}").stdout.strip()
                    if merges_out:
                        notes.append(f"train #{slot.pr.number}: ejected (contains merge commits)")
                        if slot.branch in existing_trees:
                            refs_to_delete.add(slot.branch)
                        continue
                    _git(work, "checkout", "-q", "--detach", train_tip)
                    if merge_base != fetched_head:
                        cp = _git(work, "cherry-pick", f"{merge_base}..{fetched_head}", check=False)
                        if cp.returncode != 0:
                            _git(work, "cherry-pick", "--abort", check=False)
                            _git(work, "reset", "--hard", "-q", train_tip, check=False)
                            notes.append(f"train #{slot.pr.number}: ejected (rebase conflict on speculative tip)")
                            if slot.branch in existing_trees:
                                refs_to_delete.add(slot.branch)
                            continue
                    new_tip = _git(work, "rev-parse", "HEAD").stdout.strip()
                    new_tree = _git(work, "rev-parse", "HEAD^{tree}").stdout.strip()
                    if slot.push and failed_train_trees and failed_train_trees.get(slot.branch) == new_tree:
                        _git(work, "reset", "--hard", "-q", train_tip, check=False)
                        notes.append(f"train #{slot.pr.number}: ejected ({slot.branch} failed checks at tree {new_tree[:7]})")
                        continue
                    train_tip = new_tip
                    if not slot.push:
                        continue
                    if existing_trees.get(slot.branch) == new_tree:
                        notes.append(f"train #{slot.pr.number}: {slot.branch} unchanged (tree {new_tree[:7]})")
                        continue
                    push_proc = _git(
                        work,
                        "push",
                        "--force",
                        "origin",
                        f"{new_tip}:refs/heads/{slot.branch}",
                        network=True,
                        check=False,
                    )
                    if push_proc.returncode == 0:
                        notes.append(f"train #{slot.pr.number}: pushed {slot.branch} ({new_tip[:7]}, tree {new_tree[:7]})")
                    else:
                        notes.append(f"train #{slot.pr.number}: failed to push {slot.branch}: {push_proc.stderr.strip()}")

            for ref in sorted(refs_to_delete):
                del_proc = _git(work, "push", "origin", f":refs/heads/{ref}", network=True, check=False)
                if del_proc.returncode == 0:
                    notes.append(f"train cleanup: deleted {ref}")
                else:
                    notes.append(f"train cleanup: could not delete {ref}: {del_proc.stderr.strip()}")
        return notes

    def populate_patch_ids(self, prs: list[PR]) -> None:
        """Compute current patch_id for candidate PRs that may carry over a prior review."""
        for pr in prs:
            if not needs_patch_id(pr):
                continue
            if not pr.base or not pr.head:
                pr.patch_id = None
                continue
            try:
                diff_text = self.run(
                    "api",
                    "-H",
                    "Accept: application/vnd.github.v3.diff",
                    f"repos/{self.repo}/compare/{pr.base}...{pr.head}",
                )
            except RuntimeError:
                pr.patch_id = None
                continue
            pr.patch_id = pr_review.compute_patch_id(diff_text)

    def risk_bypass_value(self) -> tuple[str | None, str | None]:
        """Read ``RISK_BYPASS``: the environment wins, else the repository variable.

        Returns (value, error); a failed lookup reads as unset, so the switch fails closed.
        """
        if RISK_BYPASS_VAR in os.environ:
            return os.environ[RISK_BYPASS_VAR], None
        try:
            return self.run("variable", "get", RISK_BYPASS_VAR, "--repo", self.repo).strip(), None
        except RuntimeError as error:
            return None, str(error)

    def audit_bypass(self, pr: PR, holds: list[str], severity: str, until: date, merge_commit: str) -> None:
        """Record a bypassed merge: one ``risk-bypass`` event line and a PR comment naming the holds."""
        event = {
            "event": "risk-bypass",
            "pr": pr.number,
            "head": pr.head,
            "merge_commit": merge_commit,
            "holds": holds,
            "severity": severity,
            "until": until.isoformat(),
            "adr": "0012",
            "at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        }
        line = json.dumps(event, sort_keys=True)
        print(f"{BYPASS_MARKER}: {line}", flush=True)
        body = (
            f"Merged by the merge gate under the ADR 0012 pre-production risk bypass "
            f"(`{RISK_BYPASS_VAR}={severity};{until.isoformat()}`). Skipped owner-merge hold(s): "
            f"{', '.join(f'`{h}`' for h in holds)}.\n\n<!-- {BYPASS_MARKER}: {line} -->\n"
        )
        self.run("pr", "comment", str(pr.number), "--repo", self.repo, "--body", body)

    def head_readiness(self, pr: PR) -> Readiness:
        """The readiness rule on the PR's live head; a moved head is never ready."""
        try:
            head, contexts = fetch_pr_contexts(self.repo, pr.number, gh=self.run)
        except (KeyError, TypeError, ValueError) as error:
            raise RuntimeError(f"could not read checks on #{pr.number}: {error!r}") from error
        if head != pr.head:
            return Readiness(False, [f"head moved to {head[:7]}"])
        return readiness(contexts)

    def branch_check_runs(self, branch: str) -> dict[str, Any]:
        """REST check runs on a branch head; only a missing branch (HTTP 404/422) reads as none."""
        try:
            return json.loads(self.run("api", f"repos/{self.repo}/commits/{branch}/check-runs?per_page=100"))
        except RuntimeError as error:
            if re.search(r"HTTP (404|422)|Not Found|No commit found", str(error)):
                return {"check_runs": []}
            raise

    def gitguardian_subjects(self, prs: list[PR]) -> list[gitguardian_followup.Subject]:
        """Open PR heads and long-lived branch heads with a failed GitGuardian check."""
        subjects = [
            gitguardian_followup.Subject("pr", f"#{p.number}", p.head, p.gitguardian_runs)
            for p in prs
            if p.gitguardian_runs
        ]
        for branch in FOLLOW_UP_BRANCHES:
            subject = gitguardian_followup.branch_subject(branch, self.branch_check_runs(branch))
            if subject:
                subjects.append(subject)
        return subjects

    def rebase_branch(self, pr: PR) -> str:
        """Rebase the PR branch onto the base via the branch-update mutation (#947)."""
        mutation = (
            "mutation($id: ID!, $head: GitObjectID!) { updatePullRequestBranch(input: "
            "{pullRequestId: $id, expectedHeadOid: $head, updateMethod: REBASE}) { pullRequest { headRefOid } } }"
        )
        out = json.loads(self.run("api", "graphql", "-f", f"query={mutation}", "-F", f"id={pr.node_id}", "-F", f"head={pr.head}"))
        return f"rebased onto {BASE} as {out['data']['updatePullRequestBranch']['pullRequest']['headRefOid'][:7]}"

    def request_dependabot_rebase(self, pr: PR) -> str:
        """Post the rebase command as an actor Dependabot honors (#947).

        Dependabot honors ``@dependabot rebase`` from an actor with push access:
        the workflow's own token (``github-actions[bot]`` with ``contents: write``,
        passed as ``COMMANDS_TOKEN``) qualifies, while the Release-Gate App's
        comments are ignored ("only users with push access"). Local runs have no
        ``COMMANDS_TOKEN`` and post as the caller (the owner), which Dependabot
        also honors.
        """
        token = os.environ.get("COMMANDS_TOKEN")
        if not token:
            self.run("pr", "comment", str(pr.number), "--repo", self.repo, "--body", REBASE_COMMAND)
            return "asked Dependabot to rebase"
        result = subprocess.run(
            ["gh", "pr", "comment", str(pr.number), "--repo", self.repo, "--body", REBASE_COMMAND],
            capture_output=True, text=True,
            env={**os.environ, "GH_TOKEN": token},
        )
        if result.returncode != 0:
            raise RuntimeError(f"gh pr comment failed: {result.stderr.strip()}")
        return "asked Dependabot to rebase"

    def failed_batches(self, batch_bots: frozenset[str] | None = None) -> list[merge_batch.FailedBatch]:
        """Read recent closed failed `integration/batch-*` PRs for level-triggered bisect memory."""
        effective_bots = batch_bots if batch_bots is not None else batch_bot_set()
        try:
            data = json.loads(
                self.run(
                    "api",
                    "graphql",
                    "-f",
                    f"query={CLOSED_BATCH_QUERY}",
                    "-F",
                    f"owner={self.owner}",
                    "-F",
                    f"name={self.name}",
                )
            )
            nodes = ((data["data"]["repository"].get("pullRequests") or {}).get("nodes") or [])
        except (RuntimeError, KeyError, TypeError, json.JSONDecodeError):
            return []

        results: list[merge_batch.FailedBatch] = []
        for node in nodes:
            if not isinstance(node, dict):
                continue
            head_ref = str(node.get("headRefName") or "")
            if not merge_batch.is_batch_branch(head_ref):
                continue
            author_obj = node.get("author") or {}
            author_login = str(author_obj.get("login") or "") if isinstance(author_obj, dict) else ""
            is_bot = (author_obj.get("__typename") == "Bot") if isinstance(author_obj, dict) else False
            if not merge_batch.is_batch_pr_author(
                author_login,
                bot=is_bot,
                fork=bool(node.get("isCrossRepository")),
                owner=self.owner,
                batch_bots=effective_bots,
            ):
                continue
            commit = ((node.get("commits") or {}).get("nodes") or [{}])[0].get("commit", {})
            contexts = ((commit.get("statusCheckRollup") or {}).get("contexts") or {}).get("nodes", [])
            rollup = rollup_state(contexts)
            comments = ((node.get("comments") or {}).get("nodes") or [])
            failed = merge_batch.parse_failed_batch(str(node.get("body") or ""), comments, rollup=rollup)
            if failed is not None:
                results.append(failed)
        return results

    def delete_branch(self, branch: str) -> None:
        """Best-effort delete a same-repository branch ref."""
        if not self.apply or not branch:
            return
        try:
            self.run("api", "-X", "DELETE", f"repos/{self.repo}/git/refs/heads/{branch}")
        except RuntimeError as error:
            if not re.search(r"HTTP (404|422)|Reference does not exist|Not Found", str(error)):
                raise

    def create_batch(
        self,
        candidates: list[PR],
        remote_url: str | None = None,
        token: str | None = None,
    ) -> str:
        """Linearly stack ready candidate PRs onto `integration/batch-*` and open one PR."""
        nums = ", ".join(f"#{p.number}" for p in candidates)
        if not self.apply:
            return f"dry run (would batch {nums})"

        url = remote_url or f"https://github.com/{self.repo}.git"
        auth_args: list[str] = []
        if url.startswith("https://"):
            effective_token = token if token is not None else os.environ.get("GH_TOKEN", "")
            if effective_token:
                basic = base64.b64encode(f"x-access-token:{effective_token}".encode("utf-8")).decode("ascii")
                auth_args = ["-c", f"http.https://github.com/.extraheader=AUTHORIZATION: basic {basic}"]

        def _git(cwd: Path, *git_args: str, network: bool = False, check: bool = True) -> subprocess.CompletedProcess[str]:
            cmd = ["git", *(auth_args if network else []), *git_args]
            proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
            if check and proc.returncode != 0:
                sub = git_args[0] if git_args else "git"
                raise RuntimeError(f"git {sub} failed: {proc.stderr.strip()}")
            return proc

        with tempfile.TemporaryDirectory(prefix="merge-batch-") as tmp:
            work = Path(tmp)
            _git(work, "init", "-q")
            _git(work, "config", "user.name", "merge-gate[bot]")
            _git(work, "config", "user.email", "merge-gate[bot]@users.noreply.github.com")
            _git(work, "remote", "add", "origin", url)

            stack = merge_batch.stack_candidates_in_worktree(work, BASE, candidates, _git)
            if len(stack.stacked) < 2:
                skip_note = "; ".join(f"#{n}: {r}" for n, r in stack.skipped)
                if stack.stacked:
                    solo = next((p for p in candidates if p.number == stack.stacked[0].number), candidates[0])
                    if solo.dependabot and not solo.rebase_refused:
                        fallback = self.request_dependabot_rebase(solo)
                    else:
                        fallback = self.rebase_branch(solo)
                    return f"fewer than 2 PRs stacked cleanly ({skip_note}); fell back to single rebase on #{solo.number} ({fallback})"
                return f"{NOT_READY}: no candidates could stack cleanly ({skip_note})"

            manifest = merge_batch.BatchManifest(
                version=merge_batch.MANIFEST_VERSION,
                base_sha=stack.base_sha,
                members=stack.stacked,
            )
            branch = merge_batch.make_batch_branch_name(stack.base_sha, stack.stacked)
            _git(
                work,
                "push",
                "--force",
                "origin",
                f"{stack.tip_sha}:refs/heads/{branch}",
                network=True,
            )

        by_num = {p.number: p for p in candidates}
        title = merge_batch.render_batch_pr_title(stack.stacked)
        body = merge_batch.render_batch_pr_body(manifest, by_num, skipped=stack.skipped)
        pr_url = self.run(
            "pr",
            "create",
            "--repo",
            self.repo,
            "--base",
            BASE,
            "--head",
            branch,
            "--title",
            title,
            "--body",
            body,
        ).strip()
        stacked_nums = ", ".join(f"#{m.number}" for m in stack.stacked)
        extra = f"; skipped {', '.join(f'#{n} ({r})' for n, r in stack.skipped)}" if stack.skipped else ""
        return f"opened {pr_url or branch} for {stacked_nums} (tip {stack.tip_sha[:7]}){extra}"

    def close_batch(self, batch_pr: PR, reason: str, *, failed: bool = False) -> str:
        """Close an obsolete or failed batch PR with a clear comment and delete its branch."""
        if not self.apply:
            return f"dry run (would close #{batch_pr.number}: {reason})"
        manifest = merge_batch.parse_manifest(batch_pr.body)
        lines = [
            f"Closing linear batch PR #{batch_pr.number}: {reason}.",
        ]
        if failed and manifest is not None:
            lines += ["", merge_batch.format_result_marker("failed", manifest, reason)]
        self.run("pr", "comment", str(batch_pr.number), "--repo", self.repo, "--body", "\n".join(lines))
        self.run("pr", "close", str(batch_pr.number), "--repo", self.repo)
        self.delete_branch(batch_pr.head_ref)
        prefix = "closed failed batch" if failed else "closed batch"
        return f"{prefix} #{batch_pr.number} ({reason})"

    def merge_batch(
        self,
        batch_pr: PR,
        prs_by_num: dict[int, PR],
        *,
        trusted_bots: frozenset[str] = DEFAULT_TRUSTED_BOTS,
        bypass: tuple[str, date] | None = None,
    ) -> str:
        """Rebase-merge a green batch PR into `develop`, audit bypasses, and close source PRs."""
        if not self.apply:
            return "dry run"
        manifest = merge_batch.parse_manifest(batch_pr.body)
        if manifest is None:
            return f"{NOT_READY} at {batch_pr.head[:7]}: missing or invalid merge-batch manifest"
        live = self.head_readiness(batch_pr)
        if not live.ready:
            return f"{NOT_READY} at {batch_pr.head[:7]}: {'; '.join(live.blocking)}"

        effective_bypass = bypass
        member_lifted: dict[int, list[str]] = {}
        for member in manifest.members:
            current = json.loads(
                self.run("pr", "view", str(member.number), "--repo", self.repo, "--json", "state,isDraft,headRefOid,body")
            )
            if current.get("state") != "OPEN":
                return f"{NOT_READY} at {batch_pr.head[:7]}: member #{member.number} is {current.get('state')}"
            if current.get("isDraft"):
                return f"{NOT_READY} at {batch_pr.head[:7]}: member #{member.number} converted to draft"
            if str(current.get("headRefOid") or "") != member.head:
                return f"{NOT_READY} at {batch_pr.head[:7]}: member #{member.number} head moved"
            base_pr = prs_by_num.get(member.number)
            if base_pr is None:
                return f"{NOT_READY} at {batch_pr.head[:7]}: member #{member.number} missing from snapshot"
            live_pr = replace(base_pr, body=str(current.get("body") or ""))
            lifted = bypassed_holds(
                live_pr,
                effective_bypass[0] if effective_bypass else None,
                owner=self.owner,
                trusted_bots=trusted_bots,
            )
            if lifted:
                live_value, _ = self.risk_bypass_value()
                live_bypass = parse_risk_bypass(live_value)
                if not live_bypass:
                    return f"{NOT_READY} at {batch_pr.head[:7]}: {RISK_BYPASS_VAR} is no longer active"
                effective_bypass = live_bypass
                lifted = bypassed_holds(live_pr, effective_bypass[0], owner=self.owner, trusted_bots=trusted_bots)
            owner_reasons, _ = owner_merge(
                live_pr,
                owner=self.owner,
                trusted_bots=trusted_bots,
                bypass_ceiling=effective_bypass[0] if effective_bypass else None,
            )
            if owner_reasons:
                return f"{NOT_READY} at {batch_pr.head[:7]}: member #{member.number} owner-merge rule now applies: {'; '.join(owner_reasons)}"
            if lifted:
                member_lifted[member.number] = lifted

        self.run("pr", "merge", str(batch_pr.number), "--repo", self.repo, "--rebase", "--match-head-commit", batch_pr.head)
        state = json.loads(self.run("pr", "view", str(batch_pr.number), "--repo", self.repo, "--json", "state,mergeCommit"))
        if state["state"] != "MERGED":
            raise RuntimeError(f"batch #{batch_pr.number} not merged (state {state['state']})")
        merge_commit = state["mergeCommit"]["oid"]

        landed_by_member: dict[int, list[str]] = {}
        if manifest.total_commits > 0:
            try:
                commits_data = json.loads(
                    self.run(
                        "api",
                        f"repos/{self.repo}/commits?sha={merge_commit}&per_page={min(100, manifest.total_commits)}",
                    )
                )
                if isinstance(commits_data, list):
                    shas = [str(c.get("sha") or "") for c in commits_data if isinstance(c, dict) and c.get("sha")]
                    landed_by_member = merge_batch.map_landed_commits(shas, manifest.members)
            except (RuntimeError, ValueError, TypeError):
                landed_by_member = {}

        warnings: list[str] = []
        for member in manifest.members:
            member_pr = prs_by_num.get(member.number)
            landed_shas = landed_by_member.get(member.number, [])
            if member.number in member_lifted and effective_bypass and member_pr is not None:
                try:
                    self.audit_bypass(
                        member_pr,
                        member_lifted[member.number],
                        effective_bypass[0],
                        effective_bypass[1],
                        landed_shas[-1] if landed_shas else merge_commit,
                    )
                except RuntimeError as error:
                    warnings.append(f"#{member.number} audit comment failed: {error}")
            comment = merge_batch.render_member_close_comment(batch_pr.number, landed_shas, merge_commit)
            try:
                self.run("pr", "comment", str(member.number), "--repo", self.repo, "--body", comment)
            except RuntimeError as error:
                warnings.append(f"#{member.number} comment failed: {error}")
            try:
                if member_pr is not None and not member_pr.dependabot and not member_pr.fork:
                    try:
                        self.run("pr", "close", str(member.number), "--repo", self.repo, "--delete-branch")
                    except RuntimeError:
                        self.run("pr", "close", str(member.number), "--repo", self.repo)
                else:
                    self.run("pr", "close", str(member.number), "--repo", self.repo)
            except RuntimeError as error:
                warnings.append(f"#{member.number} close failed: {error}")

        try:
            self.delete_branch(batch_pr.head_ref)
        except RuntimeError as error:
            warnings.append(f"delete {batch_pr.head_ref} failed: {error}")

        integrated = ", ".join(f"#{m.number}" for m in manifest.members)
        warn_text = f" (warnings: {'; '.join(warnings)})" if warnings else ""
        return f"merged as {merge_commit[:7]} (integrated {integrated}){warn_text}"

    def execute(self, action: str, pr: PR, bypass: tuple[list[str], str, date] | None = None) -> str:
        """Run one planned action; ``bypass`` carries the lifted holds, ceiling and expiry of a bypassed merge."""
        if not self.apply:
            return "dry run"
        if action == "merge":
            # The plan read a snapshot; re-apply the green-CI rule to the live head (#635).
            live = self.head_readiness(pr)
            if not live.ready:
                return f"{NOT_READY} at {pr.head[:7]}: {'; '.join(live.blocking)}"
            current = json.loads(self.run("pr", "view", str(pr.number), "--repo", self.repo, "--json", "body"))
            current_pr = replace(pr, body=str(current.get("body") or ""))
            owner_reasons, _ = owner_merge(current_pr, owner=self.owner,
                                           bypass_ceiling=bypass[1] if bypass else None)
            if owner_reasons:
                return f"{NOT_READY} at {pr.head[:7]}: owner-merge rule now applies: {'; '.join(owner_reasons)}"
            self.run("pr", "merge", str(pr.number), "--repo", self.repo, "--rebase", "--match-head-commit", pr.head)
            state = json.loads(self.run("pr", "view", str(pr.number), "--repo", self.repo, "--json", "state,mergeCommit"))
            if state["state"] != "MERGED":
                raise RuntimeError(f"#{pr.number} not merged (state {state['state']})")
            merge_commit = state["mergeCommit"]["oid"]
            if bypass:
                try:
                    self.audit_bypass(pr, bypass[0], bypass[1], bypass[2], merge_commit)
                except RuntimeError as error:
                    raise RuntimeError(f"merged as {merge_commit[:7]}, but the risk-bypass audit comment failed: {error}")
                return f"merged as {merge_commit[:7]} ({RISK_BYPASS_VAR}={bypass[1]} lifted {', '.join(bypass[0])})"
            return f"merged as {merge_commit[:7]}"
        if action == "update" and pr.dependabot:
            self.run("pr", "comment", str(pr.number), "--repo", self.repo, "--body", REBASE_COMMAND)
            return "asked Dependabot to rebase"
        if action == "update":
            return self.rebase_branch(pr)
        raise ValueError(action)


def gate_runs(repo: str, token: str) -> list[dict[str, Any]]:
    out = subprocess.run(
        ["gh", "api", f"repos/{repo}/actions/workflows/merge-gate.yml/runs?per_page=50", "--jq", ".workflow_runs"],
        capture_output=True, text=True, check=True, env={**os.environ, "GH_TOKEN": token})
    return json.loads(out.stdout)


def supersession(runs: list[dict[str, Any]], me: int) -> str | None:
    """'exit' when a newer gate run will act, 'wait' while an older one acts, else None.

    Replaces a concurrency group: canceled queued runs would mark develop's
    checks as failing, and the newest event's run always executes.
    """
    active = [r for r in runs if r["status"] in ACTIVE and r["id"] != me and r["event"] != "pull_request_target"
              and (r.get("actor") or {}).get("login") != "dependabot[bot]"]
    if any(r["id"] > me for r in active):
        return "exit"
    if any(r["id"] < me for r in active):
        return "wait"
    return None


def serialize(repo: str) -> bool:
    """Return False when a newer run supersedes this one."""
    me, token = os.environ.get("GITHUB_RUN_ID"), os.environ.get("RUNS_TOKEN")
    if not me or not token:
        return True
    deadline = time.monotonic() + 8 * 60
    while time.monotonic() < deadline:
        state = supersession(gate_runs(repo, token), int(me))
        if state != "wait":
            return state != "exit"
        time.sleep(10)
    return True


def summarize(
    rows: list[tuple[int, str, str]],
    done: list[str],
    train_notes: list[str] | None = None,
    auto_merge: str = "",
    agent_review: str = "",
    bypass: tuple[str, date] | None = None,
    batch_size: int | None = None,
) -> str:
    lines = ["## Merge gate", ""]
    if auto_merge:
        lines += [f"**Auto-merge:** `{auto_merge}` (`{AUTO_MERGE_VAR}`)", ""]
    if agent_review:
        lines += [f"**Agent review:** `{agent_review}` (`{AGENT_REVIEW_VAR}`)", ""]
    if batch_size is not None:
        batch_label = f"up to {batch_size} PRs" if batch_size >= 2 else "off"
        lines += [f"**Linear batching:** `{batch_label}` (`{BATCH_SIZE_VAR}`)", ""]
    if bypass:
        lines += [f"**Risk bypass active** at or below `{bypass[0]}` until {bypass[1].isoformat()} "
                  f"(`{RISK_BYPASS_VAR}`, ADR 0012)", ""]
    lines += ["| PR | State | Detail |", "|---|---|---|"]
    lines += [f"| #{n} | {state} | {detail} |" for n, state, detail in rows] or ["| — | idle | no ready PRs |"]
    if done:
        lines += ["", *[f"- {line}" for line in done]]
    if train_notes:
        lines += ["", "### Speculative merge train", "", *[f"- {line}" for line in train_notes]]
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY"))
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--max-merges", type=int, default=5)
    parser.add_argument("--train-depth", default=os.environ.get("MERGE_TRAIN_DEPTH", ""),
                        help="Speculative merge-train depth (0 disables; defaults to MERGE_TRAIN_DEPTH env, unset or explore follows .agents/tuning.json)")
    parser.add_argument("--batch-size", default=os.environ.get(BATCH_SIZE_VAR, ""),
                        help=f"Max PRs per linear integration batch (0 or 1 disables; defaults to {BATCH_SIZE_VAR} env or {DEFAULT_BATCH_SIZE})")
    parser.add_argument("--trusted-bot", action="append", default=[],
                        help="Additional bot login or App slug trusted for auto-merge")
    args = parser.parse_args(argv)
    if not args.repo:
        parser.error("--repo or GITHUB_REPOSITORY is required")
    if args.apply and not serialize(args.repo):
        print("Superseded by a newer merge-gate run.")
        return 0
    gh = GitHub(args.repo, args.apply)
    trusted_bots = trusted_bot_set(args.trusted_bot)
    batch_bots = batch_bot_set(args.trusted_bot)
    batch_size = merge_batch.resolve_batch_size(args.batch_size)
    merge_state = auto_merge_state(os.environ.get(AUTO_MERGE_VAR))
    bypass_value, bypass_error = gh.risk_bypass_value()
    bypass = parse_risk_bypass(bypass_value)
    # An unset AUTO_MERGE defaults on while the ADR 0012 bypass holds (#921).
    if merge_state == "off":
        merge_state = auto_merge_state(os.environ.get(AUTO_MERGE_VAR), bypass is not None)
    review_state = agent_review_state(os.environ.get(AGENT_REVIEW_VAR))
    review_pin = agent_review_pin(os.environ.get(AGENT_REVIEW_VAR))
    if review_pin["pin"]:
        review_state = f"{review_state} (pin: {review_pin['pin']})"
    elif review_pin["warning"]:
        review_state = f"{review_state} ({review_pin['warning']})"
    auto_merge = merge_state != "off"
    require_attestation = agent_review_state(os.environ.get(AGENT_REVIEW_VAR)) == "on"
    if merge_state == "defaulted-on":
        print(f"auto-merge=defaulted-on ({AUTO_MERGE_VAR} unset while {RISK_BYPASS_VAR} is active, ADR 0012): "
              f"the gate integrates eligible PRs without an {AUTO_MERGE_VAR} variable.")
    elif auto_merge:
        print(f"auto-merge=on ({AUTO_MERGE_VAR} set): the gate integrates eligible PRs.")
    else:
        print(f"auto-merge=off ({AUTO_MERGE_VAR} unset or false): the gate merges nothing; the owner merges directly.")
    if require_attestation:
        print(f"agent-review=on ({AGENT_REVIEW_VAR} set): a head-bound review attestation is required.")
    else:
        print(f"agent-review=off ({AGENT_REVIEW_VAR} unset or false): merges need no agent-review attestation; "
              f"request one with @foodsavr-agent review or ./foodsavr pr review.")
    if batch_size >= 2:
        print(f"linear-batching=on ({BATCH_SIZE_VAR} resolved to max {batch_size} PRs per integration batch).")
    else:
        print(f"linear-batching=off ({BATCH_SIZE_VAR}=0/1): single-PR integration only.")
    if bypass and not auto_merge:
        print(f"warning: {BYPASS_PAUSE_WARNING}")
    if bypass:
        print(f"risk-bypass=active ({RISK_BYPASS_VAR}={bypass[0]};{bypass[1].isoformat()}): "
              f"ADR 0012 lifts owner-merge holds at or below {bypass[0]}."
              + (" Kept holds lift too." if bypass[0] == "all" else ""))
    elif bypass_error:
        print(f"risk-bypass=inactive ({RISK_BYPASS_VAR} lookup failed: {bypass_error}).")
    else:
        print(f"risk-bypass=inactive ({RISK_BYPASS_VAR} unset, malformed, or past).")
    done: list[str] = []
    rows: list[tuple[int, str, str]] = []
    prs: list[PR] = []
    merges = 0
    status = 0
    mutated_last = False
    seen: dict[int, PR] = {}  # every PR read this run, so a PR merged here still gets its follow-up
    retried: set[int] = set()
    rebased: set[int] = set()  # PRs whose not-up-to-date merge was turned into a rebase this run (#947)
    failed_batches_local: list[merge_batch.FailedBatch] = []
    capacity: tuple[bool, str] | None = None
    for _ in range(args.max_merges * 2 + 2):
        prs = gh.prs()
        for _retry in range(3):
            if not any(p.merge_state == "UNKNOWN" and not p.draft for p in prs):
                break
            time.sleep(10)
            prs = gh.prs()
        seen.update((p.number, p) for p in prs)
        gh.populate_patch_ids(prs)
        if args.apply and require_attestation:
            for pr in prs:
                if pr.number in retried:
                    continue
                if pr.draft or pr.fork or pr.review_running or merge_batch.is_batch_branch(pr.head_ref):
                    continue
                if not quota_skipped_review(pr, owner=gh.owner, trusted_bots=trusted_bots):
                    continue
                if capacity is None:
                    capacity = pr_review.review_route_has_capacity()
                action = quota_review_retry(
                    pr, owner=gh.owner, trusted_bots=trusted_bots, capacity=capacity,
                )
                if action is None:
                    continue
                retried.add(pr.number)
                if action == "request":
                    try:
                        outcome = gh.request_review(pr)
                    except RuntimeError as error:
                        outcome = f"review re-run failed: {error}"
                        status = 1
                else:
                    outcome = action
                done.append(f"#{pr.number}: {outcome}")
                print(done[-1], flush=True)

        failed_batches: list[merge_batch.FailedBatch] = list(failed_batches_local)
        if batch_size >= 2:
            behind_count = sum(
                1 for p in prs
                if not p.draft and p.merge_state == "BEHIND" and not merge_batch.is_batch_branch(p.head_ref)
            )
            if behind_count >= 2:
                failed_batches.extend(gh.failed_batches(batch_bots=batch_bots))

        result = plan(
            prs,
            datetime.now(timezone.utc),
            owner=gh.owner,
            trusted_bots=trusted_bots,
            auto_merge=auto_merge,
            require_attestation=require_attestation,
            bypass_ceiling=bypass[0] if bypass else None,
            batch_size=batch_size,
            failed_batches=failed_batches,
            batch_bots=batch_bots,
        )
        rows = result.report
        merged = False
        replan = False
        mutated_last = False
        prs_by_num = {p.number: p for p in prs}
        for action, target in result.actions:
            if action == "create_batch":
                candidates = target
                label = ", ".join(f"#{c.number}" for c in candidates)
                try:
                    outcome = gh.create_batch(candidates)
                except RuntimeError as error:
                    outcome, status = f"failed: {error}", 1
                done.append(f"batch ({label}): {action} — {outcome}")
                print(done[-1], flush=True)
                if args.apply and not outcome.startswith(("failed", NOT_READY)):
                    mutated_last = True
                continue

            if action in {"close_batch", "fail_batch"}:
                batch_pr, reason = target
                is_failed = action == "fail_batch"
                try:
                    outcome = gh.close_batch(batch_pr, reason, failed=is_failed)
                    if is_failed:
                        manifest = merge_batch.parse_manifest(batch_pr.body)
                        if manifest is not None:
                            failed_batches_local.append(
                                merge_batch.FailedBatch(base_sha=manifest.base_sha, members=manifest.member_key)
                            )
                except RuntimeError as error:
                    outcome, status = f"failed: {error}", 1
                done.append(f"#{batch_pr.number}: {action} — {outcome}")
                print(done[-1], flush=True)
                if args.apply and not outcome.startswith(("failed", NOT_READY)):
                    mutated_last = True
                    replan = True
                continue

            if action == "rebase_batch":
                batch_pr = target
                if not args.apply:
                    outcome = "dry run"
                else:
                    try:
                        outcome = f"{gh.rebase_branch(batch_pr)}; merges on a later run once checks are green"
                    except RuntimeError as rebase_error:
                        try:
                            outcome = gh.close_batch(batch_pr, f"rebase onto {BASE} failed ({rebase_error})")
                            replan = True
                        except RuntimeError as close_error:
                            outcome, status = f"failed: {close_error}", 1
                done.append(f"#{batch_pr.number}: {action} — {outcome}")
                print(done[-1], flush=True)
                if args.apply and not outcome.startswith(("failed", NOT_READY)):
                    mutated_last = True
                continue

            if action == "merge_batch":
                batch_pr = target
                try:
                    outcome = gh.merge_batch(
                        batch_pr,
                        prs_by_num,
                        trusted_bots=trusted_bots,
                        bypass=bypass,
                    )
                except RuntimeError as error:
                    if args.apply and NOT_UP_TO_DATE.search(str(error)):
                        try:
                            outcome = f"{gh.rebase_branch(batch_pr)}; merges on a later run once checks are green"
                        except RuntimeError as rebase_error:
                            try:
                                outcome = gh.close_batch(batch_pr, f"rebase onto {BASE} failed ({rebase_error})")
                                replan = True
                            except RuntimeError as close_error:
                                outcome, status = f"failed: {close_error}", 1
                    else:
                        outcome, status = f"failed: {error}", 1
                done.append(f"#{batch_pr.number}: {action} — {outcome}")
                print(done[-1], flush=True)
                skipped = outcome.startswith(("failed", NOT_READY))
                if args.apply and not skipped:
                    mutated_last = True
                    if outcome.startswith("merged as "):
                        merged = True
                continue

            pr = target
            lifted = (bypassed_holds(pr, bypass[0] if bypass else None, owner=gh.owner, trusted_bots=trusted_bots)
                      if action == "merge" else [])
            if lifted and args.apply:
                # Re-read the switch so clearing it stops a bypassed merge in flight.
                live_value, _ = gh.risk_bypass_value()
                live_bypass = parse_risk_bypass(live_value)
                if not live_bypass:
                    done.append(f"#{pr.number}: merge skipped — {RISK_BYPASS_VAR} is no longer active")
                    print(done[-1], flush=True)
                    break
                bypass = live_bypass
            try:
                outcome = gh.execute(action, pr, bypass=(lifted, bypass[0], bypass[1]) if lifted and bypass else None)
            except RuntimeError as error:
                if action == "merge" and args.apply and NOT_UP_TO_DATE.search(str(error)):
                    if pr.number in rebased:
                        # The rebase was already requested this run; the plan re-reads on the next run.
                        outcome = f"{NOT_READY} at {pr.head[:7]}: rebase requested this run; waits for the new head's checks"
                    else:
                        # The branch ruleset requires an up-to-date head (#947): rebase the
                        # candidate the sanctioned way and merge on a later run, instead of
                        # failing the run and stalling the train behind an external rebase.
                        # Dependabot PRs get the native rebase command, posted as an actor
                        # Dependabot honors; the branch update is the fallback for a
                        # Dependabot that refused the rebase and for every other PR.
                        rebased.add(pr.number)
                        try:
                            if pr.dependabot and not pr.rebase_refused:
                                outcome = f"{gh.request_dependabot_rebase(pr)}; merges on a later run once checks are green"
                            else:
                                outcome = f"{gh.rebase_branch(pr)}; merges on a later run once checks are green"
                        except RuntimeError as update_error:
                            outcome, status = f"failed: {update_error}", 1
                else:
                    outcome, status = f"failed: {error}", 1
            done.append(f"#{pr.number}: {action} — {outcome}")
            print(done[-1], flush=True)
            skipped = outcome.startswith(("failed", NOT_READY))
            if args.apply and not skipped:
                mutated_last = True
            merged = merged or (action == "merge" and not skipped)
        merges += merged
        if status or not ((merged or replan) and args.apply) or merges >= args.max_merges:
            break

    train_notes: list[str] = []
    if status == 0:
        if mutated_last and args.apply:
            prs = gh.prs()
            gh.populate_patch_ids(prs)
        train_depth = train_depth_for(args.train_depth)
        train_states = gh.train_ref_states()
        failed_train_trees = {
            branch: state.tree_oid
            for branch, state in train_states.items()
            if state.rollup == "FAILURE" and state.tree_oid
        }
        train_plan = plan_train(
            prs,
            list(train_states),
            depth=train_depth,
            owner=gh.owner,
            trusted_bots=trusted_bots,
            auto_merge=auto_merge,
            bypass_ceiling=bypass[0] if bypass else None,
            require_attestation=require_attestation,
            batch_bots=batch_bots,
        )
        try:
            train_notes = gh.sync_train(train_plan, failed_train_trees=failed_train_trees)
        except RuntimeError as error:
            train_notes = [f"train sync warning: {error}"]
        for note in train_notes:
            print(note, flush=True)

    if args.apply:
        # A flagged secret never blocks a merge; it opens or updates a risk/security issue (#635).
        try:
            subjects = gh.gitguardian_subjects(list({**seen, **{p.number: p for p in prs}}.values()))
            notes, errors = gitguardian_followup.follow_up(args.repo, subjects, gh.run)
        except (RuntimeError, KeyError, TypeError, ValueError, OSError) as error:
            notes, errors = [], [str(error)]
        for note in notes:
            done.append(note)
            print(note, flush=True)
        for error in errors:
            done.append(f"GitGuardian follow-up failed: {error}")
            print(f"::error::{done[-1]}", flush=True)
            status = 1

    text = summarize(
        rows,
        done,
        train_notes=train_notes,
        auto_merge=merge_state,
        agent_review=review_state,
        bypass=bypass,
        batch_size=batch_size,
    )
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as handle:
            handle.write(text)
    return status


if __name__ == "__main__":
    sys.exit(main())
