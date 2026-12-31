#!/usr/bin/env python3
"""Open, update, dispatch bounded repair for, or auto-close a deduplicated triage issue for daily CI regressions."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any, Protocol

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from scripts.github.healing_dispatch import (  # noqa: E402
    EXHAUSTED_MARKER,
    FINGERPRINT_MARKER_RE,
    count_healing_attempts,
    dispatch_healing as _shared_dispatch_healing,
    extract_dispatched_fingerprints,
    extract_fingerprint,
    has_exhausted_marker,
)

ALERT_MARKER = "<!-- daily-ci-failure -->"
ISSUE_TITLE = "bug(ci): daily CI regression"
ISSUE_LABELS: tuple[str, ...] = ("type/bug", "area/ci")
DEFAULT_REPAIR_REF = "develop"
DEFAULT_MAX_ATTEMPTS = 2

TRACKED_JOBS: tuple[tuple[str, str], ...] = (
    ("gate", "Decide whether to run CI"),
    ("check", "Check & Test"),
    ("changes", "Detect changed areas"),
    ("web-validation", "Web validation"),
    ("validation-result", "Validation status (result)"),
)


class GhClient(Protocol):
    def list_open_alert_issues(self) -> list[dict[str, Any]]: ...
    def create_issue(self, title: str, body: str, labels: list[str]) -> dict[str, Any]: ...
    def update_issue_body(self, number: int, body: str) -> None: ...
    def get_issue_comments(self, number: int) -> list[dict[str, Any]]: ...
    def comment_issue(self, number: int, body: str) -> None: ...
    def close_issue(self, number: int, reason: str = "completed") -> None: ...
    def list_open_repair_prs(self, number: int, fingerprint: str) -> list[dict[str, Any]]: ...
    def dispatch_healing(self, number: int, ref: str = DEFAULT_REPAIR_REF) -> None: ...


def is_alert_issue(issue: dict[str, Any]) -> bool:
    """True only for genuine daily-CI alert issues, never issues that merely quote ALERT_MARKER (#595)."""
    if issue.get("pull_request") is not None:
        return False
    title = (issue.get("title") or "").strip()
    if title != ISSUE_TITLE:
        return False
    body = issue.get("body") or ""
    first_non_empty = next((line.strip() for line in body.splitlines() if line.strip()), "")
    return first_non_empty == ALERT_MARKER


def _pr_matches_repair(pr: dict[str, Any], number: int, fingerprint: str) -> bool:
    head = (pr.get("headRefName") or (pr.get("head") or {}).get("ref") or "").strip()
    if head == f"agent/issue-{number}":
        return True
    body = pr.get("body") or ""
    if fingerprint and fingerprint in body:
        return True
    return bool(re.search(rf"(?i)\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)\s*:?\s*#{number}\b", body))


class SubprocessGhClient:
    """GitHub CLI wrapper for daily CI triage issue reconciliation and bounded healing dispatch."""

    def __init__(self, repo: str | None = None, cwd: Path = ROOT) -> None:
        self.repo = repo or os.environ.get("GITHUB_REPOSITORY") or ""
        self.cwd = cwd

    def _repo_args(self) -> list[str]:
        return ["--repo", self.repo] if self.repo else []

    def _run(self, args: list[str]) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["gh", *args],
            cwd=self.cwd,
            capture_output=True,
            text=True,
            check=True,
        )

    def list_open_alert_issues(self) -> list[dict[str, Any]]:
        res = self._run(
            [
                "issue",
                "list",
                *self._repo_args(),
                "--state",
                "open",
                "--limit",
                "100",
                "--json",
                "number,title,body,url,labels",
            ]
        )
        issues = json.loads(res.stdout or "[]")
        matched = [issue for issue in issues if is_alert_issue(issue)]
        return sorted(matched, key=lambda issue: int(issue["number"]))

    def create_issue(self, title: str, body: str, labels: list[str]) -> dict[str, Any]:
        with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False, encoding="utf-8") as tmp:
            tmp.write(body)
            tmp_path = tmp.name
        try:
            cmd = ["issue", "create", *self._repo_args(), "--title", title, "--body-file", tmp_path]
            for label in labels:
                cmd.extend(["--label", label])
            res = self._run(cmd)
            url = res.stdout.strip().splitlines()[-1].strip()
            number = int(url.rstrip("/").split("/")[-1])
            return {
                "number": number,
                "url": url,
                "title": title,
                "body": body,
                "labels": [{"name": label} for label in labels],
            }
        finally:
            Path(tmp_path).unlink(missing_ok=True)

    def update_issue_body(self, number: int, body: str) -> None:
        with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False, encoding="utf-8") as tmp:
            tmp.write(body)
            tmp_path = tmp.name
        try:
            self._run(["issue", "edit", str(number), *self._repo_args(), "--body-file", tmp_path])
        finally:
            Path(tmp_path).unlink(missing_ok=True)

    def get_issue_comments(self, number: int) -> list[dict[str, Any]]:
        res = self._run(
            ["issue", "view", str(number), *self._repo_args(), "--json", "comments", "--jq", ".comments"]
        )
        return json.loads(res.stdout or "[]")

    def comment_issue(self, number: int, body: str) -> None:
        with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False, encoding="utf-8") as tmp:
            tmp.write(body)
            tmp_path = tmp.name
        try:
            self._run(["issue", "comment", str(number), *self._repo_args(), "--body-file", tmp_path])
        finally:
            Path(tmp_path).unlink(missing_ok=True)

    def close_issue(self, number: int, reason: str = "completed") -> None:
        self._run(["issue", "close", str(number), *self._repo_args(), "--reason", reason])

    def list_open_repair_prs(self, number: int, fingerprint: str) -> list[dict[str, Any]]:
        res = self._run(
            [
                "pr",
                "list",
                *self._repo_args(),
                "--state",
                "open",
                "--limit",
                "100",
                "--json",
                "number,url,headRefName,body",
            ]
        )
        prs = json.loads(res.stdout or "[]")
        return [pr for pr in prs if _pr_matches_repair(pr, number, fingerprint)]

    def dispatch_healing(self, number: int, ref: str = DEFAULT_REPAIR_REF) -> None:
        _shared_dispatch_healing(number, ref=ref, repo=self.repo, cwd=self.cwd, runner=self._run)


def evaluate_needs(needs: dict[str, Any]) -> tuple[str, list[dict[str, str]]]:
    """Classify daily workflow needs into ('failed', jobs), ('passed', []), or ('inconclusive', [])."""
    failed_jobs: list[dict[str, str]] = []
    results: dict[str, str] = {}
    for job_id, display_name in TRACKED_JOBS:
        entry = needs.get(job_id)
        result = str(entry.get("result") or "").strip().lower() if isinstance(entry, dict) else ""
        results[job_id] = result
        if result == "failure":
            failed_jobs.append({"id": job_id, "name": display_name, "result": result})

    if failed_jobs:
        return "failed", failed_jobs
    if all(results[job_id] == "success" for job_id, _ in TRACKED_JOBS):
        return "passed", []
    return "inconclusive", []


def compute_healing_fingerprint(
    *,
    branch: str,
    failed_jobs: list[dict[str, str]],
    failing_tests: list[str] | None = None,
) -> str:
    """Compute a deterministic healing fingerprint from branch, failing job names, and failing test IDs."""
    jobs = sorted(
        {
            (job.get("id") or job.get("name") or "").strip()
            for job in failed_jobs
            if (job.get("id") or job.get("name") or "").strip()
        }
    )
    tests = sorted({item.strip() for item in (failing_tests or []) if item and item.strip()})
    payload = json.dumps(
        {"branch": branch.strip(), "jobs": jobs, "tests": tests},
        separators=(",", ":"),
        sort_keys=True,
    )
    return f"sha256:{hashlib.sha256(payload.encode('utf-8')).hexdigest()}"


def upsert_fingerprint_in_body(body: str, fingerprint: str) -> str:
    """Ensure [body] carries exactly one healing-fingerprint marker matching [fingerprint]."""
    marker = f"<!-- healing-fingerprint:{fingerprint} -->"
    cleaned_lines = [
        line
        for line in (body or "").splitlines()
        if not FINGERPRINT_MARKER_RE.fullmatch(line.strip())
    ]
    cleaned_lines = [FINGERPRINT_MARKER_RE.sub("", line).rstrip() for line in cleaned_lines]
    inserted = False
    out: list[str] = []
    for line in cleaned_lines:
        out.append(line)
        if not inserted and line.strip() == ALERT_MARKER:
            out.append(marker)
            inserted = True
    if not inserted:
        out.insert(0, marker)
    return "\n".join(out).rstrip() + "\n"


def _short_sha(sha: str) -> str:
    clean = sha.strip()
    return clean[:12] if clean else "unknown"


def render_issue_body(
    *,
    sha: str,
    run_url: str,
    failed_jobs: list[dict[str, str]],
    fingerprint: str,
    failing_tests: list[str] | None = None,
    branch: str = "daily",
) -> str:
    job_lines = [f"- **{job['name']}** (`{job['id']}`): `{job['result']}`" for job in failed_jobs]
    test_items = sorted({item.strip() for item in (failing_tests or []) if item and item.strip()})
    lines = [
        ALERT_MARKER,
        f"<!-- healing-fingerprint:{fingerprint} -->",
        "",
        f"A `Pull Request` workflow run on the `{branch}` release channel failed. "
        "This blocks deploying the failing commit to `foodsavr-test-daily` and blocks downstream promotions until resolved.",
        "",
        "## Latest Failure",
        "",
        f"- **Branch:** `{branch}`",
        f"- **Commit SHA:** `{sha or 'unknown'}`",
        f"- **Fingerprint:** `{fingerprint}`",
        f"- **Workflow Run:** {run_url or 'n/a'}",
        "",
        "### Failing Jobs",
        *job_lines,
    ]
    if test_items:
        lines.extend(["", "### Failing Tests", *[f"- `{test_id}`" for test_id in test_items]])
    lines.extend(
        [
            "",
            "This issue updates automatically on subsequent `daily` failures and closes once a `daily` run passes cleanly.",
        ]
    )
    if os.environ.get("GITHUB_ACTIONS") == "true":
        lines.extend(
            [
                "",
                "Agent-Session: "
                f"github-actions:{os.environ.get('GITHUB_REPOSITORY', 'unknown')}/"
                f"{os.environ.get('GITHUB_RUN_ID', 'unknown')}/{os.environ.get('GITHUB_RUN_ATTEMPT') or '1'}",
            ]
        )
    return "\n".join(lines) + "\n"


def render_failure_comment(
    *,
    sha: str,
    run_url: str,
    failed_jobs: list[dict[str, str]],
    fingerprint: str,
    failing_tests: list[str] | None = None,
    branch: str = "daily",
) -> str:
    job_lines = [f"- **{job['name']}** (`{job['id']}`): `{job['result']}`" for job in failed_jobs]
    test_items = sorted({item.strip() for item in (failing_tests or []) if item and item.strip()})
    lines = [
        f"### Daily CI Still Failing (`{_short_sha(sha)}`)",
        "",
        f"- **Branch:** `{branch}`",
        f"- **Commit SHA:** `{sha or 'unknown'}`",
        f"- **Fingerprint:** `{fingerprint}`",
        f"- **Workflow Run:** {run_url or 'n/a'}",
        "",
        "#### Failing Jobs",
        *job_lines,
    ]
    if test_items:
        lines.extend(["", "#### Failing Tests", *[f"- `{test_id}`" for test_id in test_items]])
    return "\n".join(lines) + "\n"


def render_dispatch_comment(*, attempt: int, fingerprint: str, ref: str) -> str:
    return (
        f"<!-- healing-attempt:{attempt} -->\n"
        f"<!-- healing-dispatched-fingerprint:{fingerprint} -->\n"
        f"Dispatched bounded autonomous healing (`agent-ops.yml` implement, `healing_mode=true`) "
        f"on ref `{ref}` for fingerprint `{fingerprint}` (attempt {attempt}).\n"
    )


def render_exhausted_comment(*, attempts: int, max_attempts: int, fingerprint: str) -> str:
    return (
        f"{EXHAUSTED_MARKER}\n"
        f"Bounded autonomous repair attempts are exhausted ({attempts}/{max_attempts} attempts reached "
        f"for this alert issue; latest fingerprint `{fingerprint}`). No further repair will be dispatched automatically.\n"
    )


def render_recovery_comment(*, sha: str, run_url: str, branch: str = "daily") -> str:
    lines = [
        f"### Daily CI Recovered (`{_short_sha(sha)}`)",
        "",
        f"- **Branch:** `{branch}`",
        f"- **Commit SHA:** `{sha or 'unknown'}`",
        f"- **Workflow Run:** {run_url or 'n/a'}",
        "",
        "All required `daily` checks (`Check & Test` and `Validation`) succeeded. Closing automatically.",
    ]
    return "\n".join(lines) + "\n"


def _maybe_dispatch_repair(
    *,
    number: int | None,
    fingerprint: str,
    gh: GhClient,
    auto_heal_enabled: bool,
    repair_ref: str,
    max_attempts: int,
    dry_run: bool,
) -> str:
    if not auto_heal_enabled:
        return "disabled"
    if number is None:
        return "would_dispatch" if dry_run else "skipped"

    comments = gh.get_issue_comments(number)
    dispatched = extract_dispatched_fingerprints(comments)
    if fingerprint in dispatched:
        return "already_dispatched"

    if gh.list_open_repair_prs(number, fingerprint):
        return "repair_pr_open"

    attempts = count_healing_attempts(comments)
    if attempts >= max_attempts:
        if not has_exhausted_marker(comments):
            if not dry_run:
                gh.comment_issue(
                    number,
                    render_exhausted_comment(
                        attempts=attempts,
                        max_attempts=max_attempts,
                        fingerprint=fingerprint,
                    ),
                )
            return "would_exhaust" if dry_run else "exhausted"
        return "already_exhausted"

    next_attempt = attempts + 1
    if not dry_run:
        gh.dispatch_healing(number, ref=repair_ref)
        gh.comment_issue(
            number,
            render_dispatch_comment(attempt=next_attempt, fingerprint=fingerprint, ref=repair_ref),
        )
    return "would_dispatch" if dry_run else "dispatched"


def reconcile_daily_alert(
    *,
    needs: dict[str, Any],
    sha: str,
    run_url: str,
    gh: GhClient,
    branch: str = "daily",
    failing_tests: list[str] | None = None,
    auto_heal_enabled: bool = False,
    repair_ref: str = DEFAULT_REPAIR_REF,
    max_attempts: int = DEFAULT_MAX_ATTEMPTS,
    dry_run: bool = False,
) -> dict[str, Any]:
    """Open or comment on a deduplicated triage issue on failure, dispatch bounded repair, or close on clean pass."""
    status, failed_jobs = evaluate_needs(needs)
    if status == "inconclusive":
        return {"status": status, "action": "noop", "failing_jobs": []}

    open_issues = [issue for issue in gh.list_open_alert_issues() if is_alert_issue(issue)]

    if status == "failed":
        fingerprint = compute_healing_fingerprint(
            branch=branch,
            failed_jobs=failed_jobs,
            failing_tests=failing_tests,
        )
        if not open_issues:
            body = render_issue_body(
                sha=sha,
                run_url=run_url,
                failed_jobs=failed_jobs,
                fingerprint=fingerprint,
                failing_tests=failing_tests,
                branch=branch,
            )
            created_num = None
            if not dry_run:
                created = gh.create_issue(ISSUE_TITLE, body, list(ISSUE_LABELS))
                created_num = int(created["number"])
            repair_action = _maybe_dispatch_repair(
                number=created_num,
                fingerprint=fingerprint,
                gh=gh,
                auto_heal_enabled=auto_heal_enabled,
                repair_ref=repair_ref,
                max_attempts=max_attempts,
                dry_run=dry_run,
            )
            return {
                "status": status,
                "action": "would_create" if dry_run else "created",
                "issue": created_num,
                "labels": list(ISSUE_LABELS),
                "failing_jobs": [job["name"] for job in failed_jobs],
                "fingerprint": fingerprint,
                "repair_action": repair_action,
            }

        existing = open_issues[0]
        number = int(existing["number"])
        existing_body = existing.get("body") or ""
        if extract_fingerprint(existing_body) != fingerprint and not dry_run:
            gh.update_issue_body(number, upsert_fingerprint_in_body(existing_body, fingerprint))
        comment = render_failure_comment(
            sha=sha,
            run_url=run_url,
            failed_jobs=failed_jobs,
            fingerprint=fingerprint,
            failing_tests=failing_tests,
            branch=branch,
        )
        if not dry_run:
            gh.comment_issue(number, comment)
        repair_action = _maybe_dispatch_repair(
            number=number,
            fingerprint=fingerprint,
            gh=gh,
            auto_heal_enabled=auto_heal_enabled,
            repair_ref=repair_ref,
            max_attempts=max_attempts,
            dry_run=dry_run,
        )
        return {
            "status": status,
            "action": "would_comment" if dry_run else "commented",
            "issue": number,
            "failing_jobs": [job["name"] for job in failed_jobs],
            "fingerprint": fingerprint,
            "repair_action": repair_action,
        }

    # status == "passed"
    if not open_issues:
        return {"status": status, "action": "noop", "closed": []}

    comment = render_recovery_comment(sha=sha, run_url=run_url, branch=branch)
    closed: list[int] = []
    for issue in open_issues:
        number = int(issue["number"])
        if not dry_run:
            gh.comment_issue(number, comment)
            gh.close_issue(number, reason="completed")
        closed.append(number)
    return {
        "status": status,
        "action": "would_close" if dry_run else "closed",
        "closed": closed,
    }


def _parse_failing_tests(cli_items: list[str] | None, env_value: str) -> list[str]:
    raw_items: list[str] = []
    if cli_items:
        raw_items.extend(cli_items)
    elif env_value.strip():
        raw_items.extend(re.split(r"[\n,]+", env_value))
    return [item.strip() for item in raw_items if item.strip()]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=None, help="GitHub owner/repo override")
    parser.add_argument("--sha", default=os.environ.get("COMMIT_SHA", ""), help="Checked commit SHA")
    parser.add_argument("--branch", default=os.environ.get("BRANCH_NAME", "daily"), help="Release branch name")
    parser.add_argument("--run-url", default=os.environ.get("RUN_URL", ""), help="GitHub Actions workflow run URL")
    parser.add_argument("--needs-json", default=None, help="JSON object from GitHub Actions `toJSON(needs)`")
    parser.add_argument(
        "--failing-test",
        action="append",
        dest="failing_tests",
        default=None,
        help="Failing test ID to include in the healing fingerprint (repeatable)",
    )
    parser.add_argument(
        "--auto-heal-enabled",
        action="store_true",
        default=os.environ.get("AUTO_HEAL_ENABLED", "").strip().lower() == "true",
        help="Dispatch bounded autonomous repair when a new fingerprint appears",
    )
    parser.add_argument(
        "--repair-ref",
        default=os.environ.get("REPAIR_REF", DEFAULT_REPAIR_REF),
        help="Branch ref for healing dispatch (default: develop)",
    )
    parser.add_argument(
        "--max-attempts",
        type=int,
        default=DEFAULT_MAX_ATTEMPTS,
        help="Maximum bounded repair attempts per alert issue (default: 2)",
    )
    parser.add_argument("--dry-run", action="store_true", help="Report intended action without mutating issues")
    parser.add_argument(
        "--soft-fail",
        action="store_true",
        help="Warn and exit 0 on transient GitHub CLI/API errors so Pull Request checks stay green",
    )
    args = parser.parse_args(argv)

    raw_needs = args.needs_json if args.needs_json is not None else os.environ.get("NEEDS_JSON", "")
    if not raw_needs.strip():
        parser.error("Provide --needs-json or set NEEDS_JSON")
        return 2
    try:
        needs = json.loads(raw_needs)
    except json.JSONDecodeError as exc:
        parser.error(f"Invalid NEEDS_JSON: {exc}")
        return 2
    if not isinstance(needs, dict):
        parser.error("NEEDS_JSON must decode to a JSON object")
        return 2

    failing_tests = _parse_failing_tests(args.failing_tests, os.environ.get("FAILING_TESTS", ""))
    gh = SubprocessGhClient(repo=args.repo)
    try:
        result = reconcile_daily_alert(
            needs=needs,
            sha=args.sha,
            run_url=args.run_url,
            gh=gh,
            branch=args.branch,
            failing_tests=failing_tests,
            auto_heal_enabled=args.auto_heal_enabled,
            repair_ref=args.repair_ref,
            max_attempts=args.max_attempts,
            dry_run=args.dry_run,
        )
    except (subprocess.CalledProcessError, OSError) as exc:
        if args.soft_fail:
            detail = exc.stderr.strip() if isinstance(exc, subprocess.CalledProcessError) and exc.stderr else str(exc)
            print(f"::warning::Daily CI triage alert skipped after GitHub API error: {detail}", file=sys.stderr)
            return 0
        raise

    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
