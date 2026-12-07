"""Shared GitHub check evaluation: the green-CI rule (#635) for the merge gate, promotion and agents.

Check classes live in `.github/check-classes.json`; this module is their only reader.
`python3 scripts/github/checks.py ready <PR>` applies the readiness rule to a PR head.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any, Callable

QUEUE_CHECK = "Detect changed areas"
ANY_JOB = "*"
CLASSES_PATH = Path(__file__).resolve().parents[2] / ".github/check-classes.json"
FAILED = {"FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE", "STALE"}
GREEN = {"SUCCESS", "SKIPPED", "NEUTRAL"}
NO_BLOCKING_CHECKS = "no blocking check reported on this head"


@dataclass(frozen=True)
class CheckClass:
    blocking: bool
    description: str = ""


@dataclass(frozen=True)
class Rule:
    cls: str
    app: str | None = None
    workflow: str | None = None
    job: str | None = None
    status: str | None = None
    review: bool = False


@dataclass(frozen=True)
class CheckClasses:
    default: str
    classes: dict[str, CheckClass]
    rules: tuple[Rule, ...] = field(default_factory=tuple)


def load_classes(path: Path = CLASSES_PATH) -> CheckClasses:
    """Read and validate the check-class data file."""
    data = json.loads(path.read_text(encoding="utf-8"))
    classes = {
        name: CheckClass(bool(spec["blocking"]), str(spec.get("description", "")))
        for name, spec in data["classes"].items()
    }
    default = data["default"]
    if default not in classes:
        raise ValueError(f"{path}: default class {default!r} is not declared")
    rules = []
    for raw in data.get("rules", []):
        rule = Rule(raw["class"], raw.get("app"), raw.get("workflow"), raw.get("job"), raw.get("status"), bool(raw.get("review")))
        if rule.cls not in classes:
            raise ValueError(f"{path}: rule {raw} names undeclared class {rule.cls!r}")
        if rule.status is None and rule.app is None and rule.workflow is None:
            raise ValueError(f"{path}: rule {raw} matches nothing (needs app, workflow or status)")
        rules.append(rule)
    return CheckClasses(default, classes, tuple(rules))


CLASSES = load_classes()


def _workflow_name(context: dict[str, Any]) -> str | None:
    return (((context.get("checkSuite") or {}).get("workflowRun") or {}).get("workflow") or {}).get("name")


def _app_slug(context: dict[str, Any]) -> str | None:
    app = (context.get("checkSuite") or {}).get("app")
    return app.get("slug") if isinstance(app, dict) else None


def _rule_matches(rule: Rule, context: dict[str, Any]) -> bool:
    if context.get("__typename") == "StatusContext":
        return rule.status is not None and rule.status == context.get("context")
    if rule.status is not None:
        return False
    if rule.app is not None and rule.app != _app_slug(context):
        return False
    if rule.workflow is not None and rule.workflow != _workflow_name(context):
        return False
    return rule.job in (None, ANY_JOB) or rule.job == context.get("name")


def _rule(context: dict[str, Any], classes: CheckClasses = CLASSES) -> Rule | None:
    return next((rule for rule in classes.rules if _rule_matches(rule, context)), None)


def check_class(context: dict[str, Any], classes: CheckClasses = CLASSES) -> str:
    """Class of a check run or status context; an unmatched check gets the default (fails safe)."""
    rule = _rule(context, classes)
    return rule.cls if rule else classes.default


def is_blocking(context: dict[str, Any]) -> bool:
    """True when the check must be green before a head is ready."""
    return CLASSES.classes[check_class(context)].blocking


def is_ignored(context: dict[str, Any]) -> bool:
    """True for non-blocking checks (third-party, advisory), ignored even while pending."""
    return not is_blocking(context)


def is_review(context: dict[str, Any]) -> bool:
    """True for adaptive review check runs (review and attestation jobs)."""
    rule = _rule(context)
    return context.get("__typename") == "CheckRun" and rule is not None and rule.review


def _key(context: dict[str, Any]) -> tuple[str | None, ...]:
    if context.get("__typename") == "StatusContext":
        return ("status", context.get("context"))
    return ("run", _workflow_name(context), context.get("name"))


def _is_skipped(context: dict[str, Any]) -> bool:
    return context.get("status") == "COMPLETED" and context.get("conclusion") == "SKIPPED"


def _workflow_run_id(context: dict[str, Any]) -> int | None:
    value = ((context.get("checkSuite") or {}).get("workflowRun") or {}).get("databaseId")
    return int(value) if value is not None else None


def _started(context: dict[str, Any]) -> datetime | None:
    value = context.get("startedAt")
    return datetime.fromisoformat(value.replace("Z", "+00:00")) if value else None


def effective_runs(contexts: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Keep the run that decides each check: workflow and check name, or status context name.

    The latest run by startedAt wins, but a SKIPPED run never supersedes a run that executed
    (label-only events create newer runs whose jobs are skipped); when every run of a key is
    skipped, the latest skipped one is used. A key with any run lacking startedAt keeps all of
    its runs, so callers whose query omits startedAt evaluate every run as before.

    A CANCELLED run is dropped when a newer run of the same workflow (higher workflow-run
    databaseId on this head) exists: concurrency cancellation supersedes it, even if the newer
    run skipped that job. A CANCELLED run with no newer workflow run still counts as cancelled.
    """
    groups: dict[tuple[str | None, ...], list[dict[str, Any]]] = {}
    for c in contexts:
        groups.setdefault(_key(c), []).append(c)
    keep: list[dict[str, Any]] = []
    for runs in groups.values():
        times = [_started(c) for c in runs]
        if len(runs) == 1 or any(t is None for t in times):
            keep.extend(runs)
            continue
        executed = [(t, c) for t, c in zip(times, runs) if not _is_skipped(c)]
        pool = executed or list(zip(times, runs))
        latest = max(t for t, _ in pool)
        keep.extend(c for t, c in pool if t == latest)
    newest: dict[str | None, int] = {}
    for c in contexts:
        run_id = _workflow_run_id(c)
        if c.get("__typename") == "CheckRun" and run_id is not None:
            name = _workflow_name(c)
            newest[name] = max(newest.get(name, run_id), run_id)

    def superseded(c: dict[str, Any]) -> bool:
        run_id = _workflow_run_id(c)
        return (
            c.get("__typename") == "CheckRun"
            and c.get("conclusion") == "CANCELLED"
            and run_id is not None
            and run_id < newest[_workflow_name(c)]
        )

    return [c for c in contexts if any(c is k for k in keep) and not superseded(c)]


def _state(context: dict[str, Any]) -> tuple[str, str]:
    """(SUCCESS | PENDING | FAILURE, raw state) of one check run or status context."""
    if context.get("__typename") == "StatusContext":
        raw = str(context.get("state") or "")
        return {"SUCCESS": "SUCCESS", "PENDING": "PENDING", "EXPECTED": "PENDING"}.get(raw, "FAILURE"), raw
    if context.get("status") != "COMPLETED":
        return "PENDING", str(context.get("status") or "QUEUED")
    raw = str(context.get("conclusion") or "")
    return ("SUCCESS" if raw in GREEN else "FAILURE"), raw


def _label(context: dict[str, Any]) -> str:
    if context.get("__typename") == "StatusContext":
        return str(context.get("context"))
    return f"{_workflow_name(context) or _app_slug(context) or 'unknown'} / {context.get('name')}"


@dataclass(frozen=True)
class Readiness:
    ready: bool
    blocking: list[str]


def readiness(contexts: list[dict[str, Any]]) -> Readiness:
    """The green-CI rule for one head (#635).

    Every blocking check (see `.github/check-classes.json`) has completed as success,
    skipped or neutral, and at least one exists. Non-blocking checks are ignored even
    while pending. `blocking` lists each check that keeps the head from being ready.
    """
    blocking: list[str] = []
    seen = False
    for c in effective_runs(contexts):
        if c.get("__typename") not in {"CheckRun", "StatusContext"} or not is_blocking(c):
            continue
        seen = True
        state, raw = _state(c)
        if state != "SUCCESS":
            blocking.append(f"{_label(c)}: {raw.lower()}")
    if not seen:
        blocking.append(NO_BLOCKING_CHECKS)
    return Readiness(not blocking, blocking)


def rollup_state(contexts: list[dict[str, Any]]) -> str | None:
    """Aggregate the blocking head checks: FAILURE, PENDING, SUCCESS, or None when there are none."""
    states = [
        _state(c)[0]
        for c in effective_runs(contexts)
        if c.get("__typename") in {"CheckRun", "StatusContext"} and is_blocking(c)
    ]
    if not states:
        return None
    return "FAILURE" if "FAILURE" in states else "PENDING" if "PENDING" in states else "SUCCESS"


TRUSTED_CHECK_APPS = {"github-actions"}


def _is_trusted_actions_check(context: dict[str, Any]) -> bool:
    if context.get("__typename") != "CheckRun":
        return False
    app = (context.get("checkSuite") or {}).get("app")
    if isinstance(app, dict):
        slug = app.get("slug")
        if slug not in TRUSTED_CHECK_APPS:
            return False
    return True


def _is_trusted_queue_check(context: dict[str, Any]) -> bool:
    return _is_trusted_actions_check(context) and context.get("name") == QUEUE_CHECK


def queue_check_state(contexts: list[dict[str, Any]]) -> tuple[bool, bool]:
    """Return (completed_success, running) for the merge-queue Validation entrypoint."""
    runs = effective_runs([c for c in contexts if _is_trusted_queue_check(c)])
    ok = any(c.get("status") == "COMPLETED" and c.get("conclusion") == "SUCCESS" for c in runs)
    running = any(c.get("status") != "COMPLETED" for c in runs)
    return ok, running


def review_check_state(contexts: list[dict[str, Any]]) -> tuple[bool, datetime | None]:
    """Return (running, started_at) for active trusted Agent review check runs on this head."""
    runs = effective_runs([
        c for c in contexts
        if _is_trusted_actions_check(c) and is_review(c)
    ])
    active = [c for c in runs if c.get("status") != "COMPLETED"]
    if not active:
        return False, None
    starts = [t for c in active if (t := _started(c)) is not None]
    return True, (max(starts) if starts else None)


def review_check_running(contexts: list[dict[str, Any]]) -> bool:
    """Return True when a trusted adaptive review check run is active on this head."""
    return review_check_state(contexts)[0]


CONTEXTS_QUERY = """
query($owner: String!, $name: String!, $number: Int!, $cursor: String) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      headRefOid
      commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 100, after: $cursor) {
        pageInfo { hasNextPage endCursor }
        nodes {
          __typename
          ... on CheckRun { name status conclusion startedAt databaseId checkSuite { app { slug } workflowRun { databaseId workflow { name } } } }
          ... on StatusContext { context state description }
        }
      } } } } }
    }
  }
}
"""


def _gh(*args: str) -> str:
    proc = subprocess.run(["gh", *args], capture_output=True, text=True, stdin=subprocess.DEVNULL, check=False)
    if proc.returncode != 0:
        raise RuntimeError((proc.stderr or proc.stdout).strip() or f"gh {args[0]} failed")
    return proc.stdout


def fetch_pr_contexts(repo: str, number: int, gh: Callable[..., str] = _gh) -> tuple[str, list[dict[str, Any]]]:
    """(head SHA, every check run and status context on it), following pagination."""
    owner, name = repo.split("/", 1)
    head = ""
    contexts: list[dict[str, Any]] = []
    cursor: str | None = None
    while True:
        args = ["api", "graphql", "-f", f"query={CONTEXTS_QUERY}", "-F", f"owner={owner}", "-F", f"name={name}",
                "-F", f"number={number}"]
        if cursor:
            args += ["-F", f"cursor={cursor}"]
        pr = json.loads(gh(*args))["data"]["repository"]["pullRequest"]
        head = pr["headRefOid"]
        commits = pr["commits"]["nodes"]
        rollup = (commits[0]["commit"].get("statusCheckRollup") or {}) if commits else {}
        page = rollup.get("contexts") or {"nodes": [], "pageInfo": {}}
        contexts += page["nodes"]
        info = page.get("pageInfo") or {}
        if not info.get("hasNextPage"):
            return head, contexts
        cursor = info.get("endCursor")


def _default_repo() -> str:
    return _gh("repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner").strip()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Apply the green-CI readiness rule (#635).")
    sub = parser.add_subparsers(dest="command", required=True)
    ready = sub.add_parser("ready", help="exit 0 only when every blocking check on the PR head is green")
    ready.add_argument("pr", type=int)
    ready.add_argument("--repo", default=None)
    args = parser.parse_args(argv)
    try:
        repo = args.repo or _default_repo()
        head, contexts = fetch_pr_contexts(repo, args.pr)
    except (RuntimeError, KeyError, TypeError, json.JSONDecodeError) as error:
        print(f"error: could not read checks for #{args.pr}: {error}", file=sys.stderr)
        return 2
    result = readiness(contexts)
    for line in result.blocking:
        print(f"blocking: {line}")
    if result.ready:
        print(f"ready: #{args.pr} at {head}; merge with --match-head-commit {head}")
        return 0
    print(f"not ready: #{args.pr} at {head} ({len(result.blocking)} blocking)")
    return 1


if __name__ == "__main__":
    sys.exit(main())
