#!/usr/bin/env python3
"""Kubernetes-style declarative AgentSystem validation and status observer.

Evaluates `.agents/system.json` (desired state) against observed local, GitHub,
and GCS state, producing standard Kubernetes-style component rows, Conditions,
and owner/agent reconciliation actions without mutating anything.
"""

from __future__ import annotations

import base64
import json
import os
import shutil
import subprocess
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable

try:
    import tomllib
except ImportError:  # Python < 3.11
    tomllib = None  # type: ignore[assignment]

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "github"))
from branch_governance import default_branch_required_checks  # noqa: E402
from daily_ci_alert import _pr_matches_repair, is_alert_issue  # noqa: E402
from healing_dispatch import extract_fingerprint  # noqa: E402
from merge_gate import (  # noqa: E402
    AGENT_REVIEW_VAR,
    AUTO_MERGE_VAR,
    RISK_BYPASS_VAR,
    agent_review_pin,
    agent_review_state,
    auto_merge_state,
    parse_risk_bypass,
)
from release_topology import TOPOLOGY_CHANNELS, UPSTREAM_REPO  # noqa: E402
from workflow_inventory import (  # noqa: E402
    DEFAULT_BRANCH_TREE_ENDPOINT,
    WORKFLOWS_ENDPOINT,
    active_orphaned_workflows,
)

API_VERSION = "agents.foodsavr.dev/v1alpha1"
KIND = "AgentSystem"
VALID_NAMESPACES = ("control-plane", "ci-runners", "observability", "delivery")

# ADR 0003: only non-revertable classes require the owner. One table, no per-row owner=.
ACTION_CLASS_OWNER = {
    "revertable": "agent",
    "billing": "owner",
    "secret": "owner",
    "deploy": "owner",
    "one-way": "owner",
    "protected-write": "owner",
}
DISABLE_ORPHANED_COMMAND = "scripts/agents/agentctl workflow disable-orphaned --apply"


def owner_for(action_class: str) -> str:
    """Map an ADR 0003 action class to the status reconcile bucket."""
    try:
        return ACTION_CLASS_OWNER[action_class]
    except KeyError as error:
        raise ValueError(f"unknown action class {action_class!r}") from error


def next_action_class(items: list[dict[str, str]]) -> str:
    """The class of the next agent step, or of the remaining owner step."""
    for item in items:
        if owner_for(item["action_class"]) == "agent":
            return item["action_class"]
    return items[0]["action_class"] if items else "revertable"


def _non_empty_str(value: Any) -> bool:
    return isinstance(value, str) and bool(value.strip())


def _non_empty_str_list(value: Any) -> bool:
    return isinstance(value, list) and bool(value) and all(_non_empty_str(item) for item in value)


def validate_system_manifest(manifest: Any, source: Path | str) -> list[str]:
    """Validate `.agents/system.json` against the AgentSystem contract."""
    errors: list[str] = []
    if not isinstance(manifest, dict):
        return [f"{source}: manifest must be a JSON object"]
    allowed_top = {"apiVersion", "kind", "metadata", "spec"}
    errors.extend(f"{source}: unknown top-level field {field}" for field in manifest if field not in allowed_top)
    if manifest.get("apiVersion") != API_VERSION:
        errors.append(f"{source}: apiVersion must be {API_VERSION!r}")
    if manifest.get("kind") != KIND:
        errors.append(f"{source}: kind must be {KIND!r}")

    metadata = manifest.get("metadata")
    if not isinstance(metadata, dict):
        errors.append(f"{source}: metadata must be an object")
    else:
        for field in ("name", "defaultBranch"):
            if not _non_empty_str(metadata.get(field)):
                errors.append(f"{source}: metadata.{field} must be a non-empty string")
        errors.extend(f"{source}: unknown metadata field {field}" for field in metadata if field not in {"name", "defaultBranch"})

    spec = manifest.get("spec")
    if not isinstance(spec, dict):
        errors.append(f"{source}: spec must be an object")
        return errors
    required_sections = {"controlPlane", "ciRunners", "router", "governance", "observability", "delivery"}
    for section in sorted(required_sections):
        if not isinstance(spec.get(section), dict):
            errors.append(f"{source}: spec.{section} must be an object")
    errors.extend(f"{source}: unknown spec section {field}" for field in spec if field not in required_sections)

    cp = spec.get("controlPlane")
    if isinstance(cp, dict):
        min_safe = cp.get("minPolicySafeProviders")
        if not isinstance(min_safe, int) or isinstance(min_safe, bool) or min_safe < 1:
            errors.append(f"{source}: spec.controlPlane.minPolicySafeProviders must be an integer >= 1")
        if not _non_empty_str(cp.get("requiredHooksPath")):
            errors.append(f"{source}: spec.controlPlane.requiredHooksPath must be a non-empty string")
        if not isinstance(cp.get("skillsSync"), bool):
            errors.append(f"{source}: spec.controlPlane.skillsSync must be a boolean")
        if cp.get("logsFormat") != "jsonl":
            errors.append(f"{source}: spec.controlPlane.logsFormat must be 'jsonl'")

    ci = spec.get("ciRunners")
    if isinstance(ci, dict):
        for field in ("providerAuthSecretsAnyOf", "agentAppSecretsAllOf", "releaseGateAppSecretsAllOf"):
            if not _non_empty_str_list(ci.get(field)):
                errors.append(f"{source}: spec.ciRunners.{field} must be a non-empty array of strings")
        if "mergeGateWorkflow" in ci and not _non_empty_str(ci.get("mergeGateWorkflow")):
            errors.append(f"{source}: spec.ciRunners.mergeGateWorkflow must be a non-empty string")
        if "autoMergeVar" in ci and not _non_empty_str(ci.get("autoMergeVar")):
            errors.append(f"{source}: spec.ciRunners.autoMergeVar must be a non-empty string")
        if "agentReviewVar" in ci and not _non_empty_str(ci.get("agentReviewVar")):
            errors.append(f"{source}: spec.ciRunners.agentReviewVar must be a non-empty string")

    router = spec.get("router")
    if isinstance(router, dict):
        if router.get("mode") not in {"local-deterministic", "remote"}:
            errors.append(f"{source}: spec.router.mode must be 'local-deterministic' or 'remote'")

    gov = spec.get("governance")
    if isinstance(gov, dict):
        if "disallowDuplicateRequiredChecks" in gov and not isinstance(gov.get("disallowDuplicateRequiredChecks"), bool):
            errors.append(f"{source}: spec.governance.disallowDuplicateRequiredChecks must be a boolean")

    obs = spec.get("observability")
    if isinstance(obs, dict):
        for field in ("autoHealVar", "telemetryPollVar", "webMonitorWorkflow"):
            if not _non_empty_str(obs.get(field)):
                errors.append(f"{source}: spec.observability.{field} must be a non-empty string")
        if "webMonitorRunName" in obs and not _non_empty_str(obs.get("webMonitorRunName")):
            errors.append(f"{source}: spec.observability.webMonitorRunName must be a non-empty string")
        if "postDeployProbeJob" in obs and not _non_empty_str(obs.get("postDeployProbeJob")):
            errors.append(f"{source}: spec.observability.postDeployProbeJob must be a non-empty string")
        if not _non_empty_str_list(obs.get("wifVarsAllOf")):
            errors.append(f"{source}: spec.observability.wifVarsAllOf must be a non-empty array of strings")
        for field_name in (
            "auditWorkflow", "auditRunName", "auditHistoryRef", "auditHistoryPath",
            "faultIntakeWorkflow", "faultIntakeRunName", "faultIntakeAuthJob",
            "feedbackIntakeRunName", "feedbackIntakeEnabledVar", "autoFeedbackPrVar",
        ):
            if field_name in obs and not _non_empty_str(obs.get(field_name)):
                errors.append(f"{source}: spec.observability.{field_name} must be a non-empty string")
        if "maxAuditAgeHours" in obs:
            hours = obs.get("maxAuditAgeHours")
            if not isinstance(hours, int) or isinstance(hours, bool) or hours < 1:
                errors.append(f"{source}: spec.observability.maxAuditAgeHours must be an integer >= 1")
    delivery = spec.get("delivery")
    if isinstance(delivery, dict):
        if not _non_empty_str(delivery.get("promoteWorkflow")):
            errors.append(f"{source}: spec.delivery.promoteWorkflow must be a non-empty string")
        if "promoteRunName" in delivery and not _non_empty_str(delivery.get("promoteRunName")):
            errors.append(f"{source}: spec.delivery.promoteRunName must be a non-empty string")
        if "dailyValidationWorkflow" in delivery and not _non_empty_str(delivery.get("dailyValidationWorkflow")):
            errors.append(f"{source}: spec.delivery.dailyValidationWorkflow must be a non-empty string")
        if "detectOrphanedWorkflows" in delivery and not isinstance(delivery.get("detectOrphanedWorkflows"), bool):
            errors.append(f"{source}: spec.delivery.detectOrphanedWorkflows must be a boolean")

    return errors


def _run_json(cmd: list[str], cwd: Path, timeout: float = 8.0, env: dict[str, str] | None = None) -> tuple[bool, Any, str]:
    try:
        proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout, check=False, env=env)
    except (OSError, subprocess.TimeoutExpired) as error:
        return False, None, str(error)
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip().splitlines()
        return False, None, detail[0] if detail else f"exit {proc.returncode}"
    text = proc.stdout.strip()
    if not text:
        return True, {}, ""
    try:
        return True, json.loads(text), ""
    except json.JSONDecodeError as error:
        return False, None, f"invalid json: {error}"


def _harness_token_cannot_list(detail: str) -> bool:
    """True when the active GH_TOKEN is a personal token without Actions secret access."""
    return "HTTP 403" in detail and "personal access token" in detail


def _gh_probe_env(*, drop_token: bool = False) -> dict[str, str]:
    """gh colors JSON when CLICOLOR_FORCE is set, which status then cannot parse."""
    env = os.environ.copy()
    env["CLICOLOR"] = "0"
    env["CLICOLOR_FORCE"] = "0"
    env["NO_COLOR"] = "1"
    env["GH_FORCE_TTY"] = "0"
    if drop_token:
        env.pop("GH_TOKEN", None)
        env.pop("GITHUB_TOKEN", None)
    return env


def default_gh_api(root: Path, endpoint: str) -> tuple[bool, Any, str]:
    if not shutil.which("gh"):
        return False, None, "gh CLI not installed"
    command = ["gh", "api", "--method", "GET", endpoint]
    ok, payload, detail = _run_json(command, cwd=root, timeout=8.0, env=_gh_probe_env())
    # A harness GH_TOKEN can hide secrets the user's gh login can already list.
    # Retry that one read without the override. A failed retry keeps the original 403.
    if ok or not _harness_token_cannot_list(detail):
        return ok, payload, detail
    if not os.environ.get("GH_TOKEN") and not os.environ.get("GITHUB_TOKEN"):
        return ok, payload, detail
    retried_ok, retried_payload, _ = _run_json(command, cwd=root, timeout=8.0, env=_gh_probe_env(drop_token=True))
    if retried_ok:
        return retried_ok, retried_payload, ""
    return ok, payload, detail


@dataclass
class LocalSnapshot:
    manifest_errors: list[str]
    skills_errors: list[str]
    log_errors: list[str]
    hooks_installed: bool
    hooks_path: str | None
    providers_read_only: dict[str, dict[str, Any]]
    providers_write: dict[str, dict[str, Any]]
    router_status: dict[str, Any]
    shell_hooks: dict[str, Any] | None = None
    vibe_trust: dict[str, Any] | None = None


def vibe_trust_status(root: Path, home: Path | None = None) -> dict[str, Any] | None:
    """Whether Mistral Vibe is installed and trusts this checkout (#931).

    Vibe loads project-local skills (`.vibe/skills/`, `.agents/skills/`) only from
    folders listed in `~/.vibe/trusted_folders.toml`; T3 worktrees under
    `~/.t3/worktrees` are not trusted by default. Read-only: never edits that file.
    Returns None when Vibe is not installed.
    """
    home = home or Path.home()
    vibe_home = home / ".vibe"
    if shutil.which("vibe") is None and not vibe_home.is_dir():
        return None
    status: dict[str, Any] = {
        "installed": True,
        "trusted_folders_file": str(vibe_home / "trusted_folders.toml"),
        "trusted": False,
    }
    file = vibe_home / "trusted_folders.toml"
    if not file.is_file():
        status["error"] = "trusted_folders.toml not found"
        return status
    if tomllib is None:
        status["error"] = "tomllib unavailable (Python < 3.11)"
        return status
    try:
        data = tomllib.loads(file.read_text(encoding="utf-8"))
    except Exception as error:
        status["error"] = f"cannot parse trusted_folders.toml: {error}"
        return status
    trusted = [str(p) for p in data.get("trusted", []) if isinstance(p, str)]
    untrusted = {str(p) for p in data.get("untrusted", []) if isinstance(p, str)}
    resolved = str(root.resolve())

    def covered(folder: str) -> bool:
        try:
            return Path(resolved).is_relative_to(Path(folder).resolve())
        except (OSError, ValueError):
            return False

    status["trusted"] = resolved not in untrusted and any(covered(p) for p in trusted)
    status["trusted_entries"] = len(trusted)
    return status


def _component(
    namespace: str,
    name: str,
    ready: str,
    status: str,
    reason: str,
    message: str,
    *,
    condition_type: str,
    action_class: str = "revertable",
    remediation: str | None = None,
) -> dict[str, Any]:
    return {
        "namespace": namespace,
        "name": name,
        "ready": ready,
        "status": status,
        "reason": reason,
        "message": message,
        "conditionType": condition_type,
        "actionClass": action_class,
        "owner": owner_for(action_class),
        "remediation": remediation,
    }


def _remediation(action_class: str, action: str) -> dict[str, str]:
    return {"action_class": action_class, "owner": owner_for(action_class), "action": action}


def _with_remediations(component: dict[str, Any], items: list[dict[str, str]]) -> dict[str, Any]:
    tagged = [_remediation(item["action_class"], item["action"]) for item in items]
    component["remediations"] = tagged
    component["remediation"] = "; ".join(item["action"] for item in tagged)
    return component


# One page of shared-workflow history fetched while searching for one operation,
# and the bounded number of pages searched before the result counts as unknown.
RUNS_PAGE = 30
RUNS_PAGE_BUDGET = 5
# Bounded number of newest completed runs scanned for an executed post-deploy probe job.
PROBE_SCAN_BUDGET = 10


# delivery/branch-ci (#635): the latest completed run of each active workflow on each
# long-lived branch, judged by the run's own conclusion (check classes decide merge
# readiness only, so a red merge-gate or advisory job still turns its run red). PR- and issue-scoped events run on the default branch but judge
# a PR or an issue, not the branch, so they are left out; a canceled or skipped run
# is no verdict, so the previous run of that workflow decides.
BRANCH_CI_SKIPPED_EVENTS = frozenset({
    "pull_request", "pull_request_target", "pull_request_review", "pull_request_review_comment",
    "issues", "issue_comment",
})
BRANCH_CI_NO_VERDICT = frozenset({"cancelled", "skipped", "stale"})
BRANCH_CI_RED = frozenset({"failure", "timed_out", "startup_failure", "action_required"})


# Issue- and label-triggered runs share a workflow with scheduled ones, so the latest
# run with a verdict can sit dozens of runs deep. Small pages are read until one holds
# such a run, up to BRANCH_CI_MAX_PAGES (latest_branch_runs then picks it).
BRANCH_CI_RUNS_PER_PAGE = 20
BRANCH_CI_MAX_PAGES = 5


def _branch_runs_endpoint(workflow_id: Any, branch: str, page: int = 1) -> str:
    # Per workflow, so a busy workflow (merge gate, label sync) cannot push another out of the page.
    return (
        f"repos/{{owner}}/{{repo}}/actions/workflows/{workflow_id}/runs?branch={branch}&status=completed"
        f"&per_page={BRANCH_CI_RUNS_PER_PAGE}&page={page}&exclude_pull_requests=true"
    )


def _has_branch_verdict(run: Any) -> bool:
    return (
        isinstance(run, dict)
        and run.get("status") == "completed"
        and run.get("conclusion") not in BRANCH_CI_NO_VERDICT
        and run.get("event") not in BRANCH_CI_SKIPPED_EVENTS
    )


def _fetch_workflow_branch_runs(
    root: Path,
    gh_api: Callable[[Path, str], tuple[bool, Any, str]],
    workflow_id: Any,
    branch: str,
) -> tuple[bool, Any, str]:
    """Completed runs of one workflow on one branch, newest first, up to the first with a verdict."""
    runs: list[Any] = []
    for page in range(1, BRANCH_CI_MAX_PAGES + 1):
        ok, payload, err = gh_api(root, _branch_runs_endpoint(workflow_id, branch, page))
        if not ok:
            return False, None, err
        batch = [r for r in (payload or {}).get("workflow_runs") or [] if isinstance(r, dict)]
        runs += batch
        if len(batch) < BRANCH_CI_RUNS_PER_PAGE or any(_has_branch_verdict(r) for r in batch):
            break
    return True, {"workflow_runs": runs}, ""


def _fetch_branch_runs(
    root: Path,
    gh_api: Callable[[Path, str], tuple[bool, Any, str]],
    workflows_result: tuple[bool, Any, str],
    branches: list[str],
) -> dict[str, tuple[bool, Any, str]]:
    """Recent completed runs of every active workflow on each branch, merged per branch."""
    ok_wf, wf_payload, _ = workflows_result
    if not ok_wf or not isinstance(wf_payload, dict):
        return {}
    ids = [w.get("id") for w in wf_payload.get("workflows") or [] if isinstance(w, dict) and w.get("state") == "active"]
    jobs = [(b, wid) for b in branches for wid in ids]
    if not jobs:
        return {b: (True, {"workflow_runs": []}, "") for b in branches}
    with ThreadPoolExecutor(max_workers=min(8, len(jobs))) as pool:
        futures = {job: pool.submit(_fetch_workflow_branch_runs, root, gh_api, job[1], job[0]) for job in jobs}
        fetched = {job: fut.result() for job, fut in futures.items()}
    merged: dict[str, tuple[bool, Any, str]] = {}
    for branch in branches:
        runs: list[Any] = []
        error = ""
        for wid in ids:
            ok, payload, err = fetched[(branch, wid)]
            if not ok:
                error = error or err or f"runs of workflow {wid} on {branch} unavailable"
                continue
            runs += [r for r in (payload or {}).get("workflow_runs") or [] if isinstance(r, dict)]
        merged[branch] = (False, None, error) if error else (True, {"workflow_runs": runs}, "")
    return merged


def latest_branch_runs(runs_payload: Any, workflows_payload: Any) -> list[tuple[str, dict[str, Any]]]:
    """(workflow name, latest run with a verdict) for each active workflow, newest-first input."""
    workflows = (workflows_payload or {}).get("workflows") if isinstance(workflows_payload, dict) else None
    names = {
        w.get("id"): str(w.get("name") or w.get("path"))
        for w in workflows or []
        if isinstance(w, dict) and w.get("state") == "active"
    }
    latest: dict[Any, dict[str, Any]] = {}
    for run in _matching_runs(runs_payload, None):
        workflow_id = run.get("workflow_id")
        if not _has_branch_verdict(run) or workflow_id not in names or workflow_id in latest:
            continue
        latest[workflow_id] = run
    return [(names[workflow_id], run) for workflow_id, run in latest.items()]


def _matching_runs(runs_payload: Any, run_name: str | None) -> list[dict[str, Any]]:
    if not isinstance(runs_payload, dict):
        return []
    runs = runs_payload.get("workflow_runs")
    if not isinstance(runs, list) or not runs:
        return []
    return [r for r in runs if isinstance(r, dict) and (not run_name or run_name in str(r.get("display_title") or ""))]


def _latest_matching_run(runs_payload: Any, run_name: str | None) -> dict[str, Any] | None:
    """Latest run, or the latest whose display title contains `run_name` (one operation of a shared workflow)."""
    matching = _matching_runs(runs_payload, run_name)
    return matching[0] if matching else None


def _latest_run_conclusion(runs_payload: Any, run_name: str | None = None) -> tuple[str | None, int | None]:
    first = _latest_matching_run(runs_payload, run_name)
    if first is None:
        return None, None
    return first.get("conclusion") or first.get("status"), first.get("id")


def _runs_page_endpoint(workflow: str, run_name: str | None, page: int = 1) -> str:
    # A shared workflow runs other operations in between; look further back for this one.
    return f"repos/{{owner}}/{{repo}}/actions/workflows/{workflow}/runs?per_page={RUNS_PAGE if run_name else 1}&page={page}"


def _search_named_run(
    root: Path,
    gh_api: Callable[[Path, str], tuple[bool, Any, str]],
    workflow: str,
    run_name: str,
    first_result: tuple[bool, Any, str],
) -> tuple[bool, Any, str]:
    """Find the latest run of one shared-workflow operation, across pages within a budget.

    Returns the page payload holding the newest matching run, or an empty run list
    when the searched history holds none: the caller must then report unknown, not
    healthy (#531).
    """
    ok, payload, err = first_result
    page = 1
    while ok:
        if _matching_runs(payload, run_name):
            return True, payload, ""
        runs = _matching_runs(payload, None)
        if len(runs) < RUNS_PAGE or page >= RUNS_PAGE_BUDGET:
            return True, {"workflow_runs": []}, ""
        page += 1
        ok, payload, err = gh_api(root, _runs_page_endpoint(workflow, run_name, page))
    return False, None, err


def _latest_probe_observation(
    root: Path,
    gh_api: Callable[[Path, str], tuple[bool, Any, str]],
    runs_result: tuple[bool, Any, str] | None,
    job_name: str,
) -> tuple[dict[str, Any] | None, str | None]:
    """Latest executed post-deploy probe job across shared-workflow runs (the job result, never the run conclusion)."""
    if not runs_result or not runs_result[0]:
        return None, None
    payload = runs_result[1]
    if not isinstance(payload, dict):
        return None, None
    scanned = 0
    for run in payload.get("workflow_runs") or []:
        if not isinstance(run, dict) or run.get("status") != "completed" or not run.get("id"):
            continue
        if scanned >= PROBE_SCAN_BUDGET:
            break
        scanned += 1
        ok_jobs, jobs_payload, _ = gh_api(root, f"repos/{{owner}}/{{repo}}/actions/runs/{run['id']}/jobs?per_page=100")
        if not ok_jobs or not isinstance(jobs_payload, dict):
            continue
        for job in jobs_payload.get("jobs") or []:
            if isinstance(job, dict) and job.get("name") == job_name and job.get("conclusion") not in (None, "skipped"):
                return run, str(job.get("conclusion"))
    return None, None


def _parse_iso(value: Any) -> datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def _decode_contents_jsonl(payload: Any) -> list[dict[str, Any]]:
    """GitHub contents API body (base64) decoded as JSONL objects."""
    if not isinstance(payload, dict):
        return []
    raw = payload.get("content")
    if not isinstance(raw, str) or not raw.strip():
        return []
    text = raw
    if payload.get("encoding") == "base64":
        try:
            text = base64.b64decode(raw).decode("utf-8")
        except (ValueError, UnicodeDecodeError):
            return []
    rows: list[dict[str, Any]] = []
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            item = json.loads(line)
        except json.JSONDecodeError:
            continue
        if isinstance(item, dict):
            rows.append(item)
    return rows


def _latest_snapshot(payload: Any) -> dict[str, Any] | None:
    rows = _decode_contents_jsonl(payload)
    return rows[-1] if rows else None


def _workflow_state(workflows_payload: Any, filename: str) -> str | None:
    workflows = (workflows_payload or {}).get("workflows") if isinstance(workflows_payload, dict) else None
    for item in workflows or []:
        if not isinstance(item, dict):
            continue
        path = str(item.get("path") or "")
        if path.endswith(f"/{filename}") or path == filename or path.endswith(filename):
            state = item.get("state")
            return str(state) if isinstance(state, str) else None
    return None


def _job_conclusion(jobs_payload: Any, job_name: str) -> str | None:
    if not isinstance(jobs_payload, dict):
        return None
    for job in jobs_payload.get("jobs") or []:
        if isinstance(job, dict) and job.get("name") == job_name:
            conclusion = job.get("conclusion")
            return str(conclusion) if conclusion else None
    return None


def branch_ci_candidates(default_branch: str) -> list[str]:
    """Every branch any release topology may promote to, after the default branch."""
    channels = [b for topology in TOPOLOGY_CHANNELS.values() for b in topology]
    return list(dict.fromkeys([default_branch, *channels]))


def _find_open_channel_repair_pr(
    root: Path,
    gh_api: Callable[[Path, str], tuple[bool, Any, str]],
) -> tuple[int, str] | None:
    """Return (pr_number, html_url) for an open repair PR addressing an open daily-CI alert issue."""
    ok_issues, issues_payload, _ = gh_api(root, "repos/{owner}/{repo}/issues?state=open&labels=area/ci&per_page=100")
    if not ok_issues or not isinstance(issues_payload, list):
        return None
    alerts = [issue for issue in issues_payload if isinstance(issue, dict) and is_alert_issue(issue)]
    if not alerts:
        return None
    ok_prs, prs_payload, _ = gh_api(root, "repos/{owner}/{repo}/pulls?state=open&per_page=100")
    if not ok_prs or not isinstance(prs_payload, list):
        return None
    for alert_issue in sorted(alerts, key=lambda item: int(item.get("number", 0))):
        issue_num = int(alert_issue["number"])
        fingerprint = extract_fingerprint(alert_issue.get("body") or "") or ""
        for pr in prs_payload:
            if not isinstance(pr, dict):
                continue
            if _pr_matches_repair(pr, issue_num, fingerprint):
                pr_num = int(pr.get("number", 0))
                pr_url = str(pr.get("html_url") or pr.get("url") or f"#{pr_num}")
                return pr_num, pr_url
    return None


def _extract_repo_remote_state(
    root: Path,
    spec: dict[str, Any],
    gh_api: Callable[[Path, str], tuple[bool, Any, str]],
    default_branch: str = "develop",
) -> dict[str, Any]:
    """Fetch GitHub API snapshots concurrently with bounded timeouts."""
    ci = spec["ciRunners"]
    obs = spec["observability"]
    delivery = spec["delivery"]
    merge_wf = ci.get("mergeGateWorkflow", "merge-gate.yml")
    monitor_wf = obs["webMonitorWorkflow"]
    promote_wf = delivery["promoteWorkflow"]
    audit_wf = obs.get("auditWorkflow") or "agent-ops.yml"
    audit_ref = obs.get("auditHistoryRef") or "agent-audit-history"
    audit_path = obs.get("auditHistoryPath") or "audits/history.jsonl"
    fault_wf = obs.get("faultIntakeWorkflow") or monitor_wf

    repo_endpoint = "repos/{owner}/{repo}"
    endpoints = {
        "repo": repo_endpoint,
        "secrets": "repos/{owner}/{repo}/actions/secrets?per_page=100",
        "variables": "repos/{owner}/{repo}/actions/variables?per_page=100",
        "branches": "repos/{owner}/{repo}/branches?per_page=100",
        "workflows": f"{repo_endpoint}/{WORKFLOWS_ENDPOINT}",
        "rulesets": "repos/{owner}/{repo}/rulesets?per_page=100",
        "merge_runs": f"repos/{{owner}}/{{repo}}/actions/workflows/{merge_wf}/runs?per_page=1",
        "monitor_runs": _runs_page_endpoint(monitor_wf, obs.get("webMonitorRunName")),
        "promote_runs": _runs_page_endpoint(promote_wf, delivery.get("promoteRunName")),
        # Post-deploy probes moved from web-monitor.yml into this workflow (#496):
        # its newest completed runs are scanned for an executed probe job.
        "probe_runs": f"repos/{{owner}}/{{repo}}/actions/workflows/{promote_wf}/runs?per_page={RUNS_PAGE}",
        "audit_runs": _runs_page_endpoint(audit_wf, obs.get("auditRunName") or "Agent Ops: audit"),
        "audit_history": f"{repo_endpoint}/contents/{audit_path}?ref={audit_ref}",
        "fault_intake_runs": _runs_page_endpoint(fault_wf, obs.get("faultIntakeRunName") or "Ops & Maintenance: fault-intake"),
        "feedback_intake_runs": _runs_page_endpoint(fault_wf, obs.get("feedbackIntakeRunName") or "Ops & Maintenance: feedback-intake"),
    }
    if delivery.get("detectOrphanedWorkflows", True):
        endpoints["default_tree"] = f"{repo_endpoint}/{DEFAULT_BRANCH_TREE_ENDPOINT}"
    results: dict[str, tuple[bool, Any, str]] = {}
    with ThreadPoolExecutor(max_workers=len(endpoints)) as pool:
        futures = {key: pool.submit(gh_api, root, ep) for key, ep in endpoints.items()}
        for key, fut in futures.items():
            results[key] = fut.result()

    # A shared workflow interleaves other operations; when the first page holds no run
    # of the wanted one, keep searching pages within a budget so unrelated runs cannot
    # hide the latest operation (#531).
    for key, workflow, run_name in (
        ("monitor_runs", monitor_wf, obs.get("webMonitorRunName")),
        ("promote_runs", promote_wf, delivery.get("promoteRunName")),
        ("audit_runs", audit_wf, obs.get("auditRunName") or "Agent Ops: audit"),
        ("fault_intake_runs", fault_wf, obs.get("faultIntakeRunName") or "Ops & Maintenance: fault-intake"),
        ("feedback_intake_runs", fault_wf, obs.get("feedbackIntakeRunName") or "Ops & Maintenance: feedback-intake"),
    ):
        if run_name:
            results[key] = _search_named_run(root, gh_api, workflow, run_name, results[key])

    for branch, result in _fetch_branch_runs(root, gh_api, results["workflows"], branch_ci_candidates(default_branch)).items():
        results[f"branch_runs:{branch}"] = result

    # Expand active branch rulesets to inspect required status checks.
    ruleset_details: list[dict[str, Any]] = []
    ok_rs, rs_payload, _ = results["rulesets"]
    if ok_rs and isinstance(rs_payload, list):
        ids = [item["id"] for item in rs_payload if isinstance(item, dict) and item.get("enforcement") == "active" and "id" in item]
        if ids:
            with ThreadPoolExecutor(max_workers=min(8, len(ids))) as pool:
                futs = [pool.submit(gh_api, root, f"repos/{{owner}}/{{repo}}/rulesets/{rid}") for rid in ids]
                for fut in futs:
                    ok_one, detail, _ = fut.result()
                    if ok_one and isinstance(detail, dict):
                        ruleset_details.append(detail)
    return {"raw": results, "ruleset_details": ruleset_details}


def observe_agent_system(
    root: Path,
    manifest: dict[str, Any],
    local: LocalSnapshot,
    *,
    offline: bool = False,
    gh_api: Callable[[Path, str], tuple[bool, Any, str]] = default_gh_api,
    now: datetime | None = None,
) -> dict[str, Any]:
    """Reconcile desired AgentSystem spec against observed state (read-only)."""
    now = now or datetime.now(timezone.utc)
    spec = manifest["spec"]
    meta = manifest["metadata"]
    cp = spec["controlPlane"]
    ci = spec["ciRunners"]
    router_spec = spec["router"]
    gov = spec["governance"]
    obs = spec["observability"]
    delivery = spec["delivery"]

    components: list[dict[str, Any]] = []

    # 1. control-plane/agentctl
    cp_issues: list[str] = []
    if local.manifest_errors:
        cp_issues.append(f"{len(local.manifest_errors)} manifest error(s)")
    if cp["skillsSync"] and local.skills_errors:
        cp_issues.append(f"{len(local.skills_errors)} skill error(s)")
    if local.log_errors:
        cp_issues.append(f"{len(local.log_errors)} JSONL log error(s)")
    shell = local.shell_hooks or {}
    if shell.get("findings"):
        kinds = ", ".join(sorted({item.get("kind", "hook") for item in shell["findings"]}))
        cp_issues.append(f"agent shell stdin hook(s): {kinds}")
    if not local.hooks_installed or local.hooks_path != cp["requiredHooksPath"]:
        cp_issues.append(f"git core.hooksPath={local.hooks_path!r} (want {cp['requiredHooksPath']!r})")
    if cp_issues:
        shell_fix = (shell.get("fix") + " ") if shell.get("findings") and shell.get("fix") else ""
        components.append(_component(
            "control-plane", "agentctl", "0/1", "Degraded", "LocalIntegrityFailed",
            "; ".join(cp_issues),
            condition_type="ControlPlaneReady",
            remediation=shell_fix + "Run `./foodsavr setup hooks`, `scripts/agents/agentctl skills sync`, and `scripts/agents/agentctl heal`.",
        ))
    else:
        components.append(_component(
            "control-plane", "agentctl", "1/1", "Ready", "Healthy",
            "Manifests, skills, JSONL logs, and git hooks are valid.",
            condition_type="ControlPlaneReady",
        ))

    # 2. control-plane/providers
    total_providers = len(local.providers_read_only)
    safe_ro = sorted(p for p, info in local.providers_read_only.items() if info.get("policy_safe"))
    safe_rw = sorted(p for p, info in local.providers_write.items() if info.get("policy_safe"))
    min_safe = cp["minPolicySafeProviders"]
    if len(safe_ro) >= min_safe and len(safe_rw) >= min_safe:
        components.append(_component(
            "control-plane", "providers", f"{len(safe_ro)}/{total_providers}", "Ready", "PolicySafeAvailable",
            f"read-only: {', '.join(safe_ro)}; workspace-write: {', '.join(safe_rw)}",
            condition_type="LocalProvidersReady",
        ))
    else:
        components.append(_component(
            "control-plane", "providers", f"{len(safe_ro)}/{total_providers}", "NotReady", "InsufficientSafeProviders",
            f"Need >= {min_safe} policy-safe provider(s); read-only={safe_ro}, workspace-write={safe_rw}",
            condition_type="LocalProvidersReady",
            remediation="Install and verify at least one policy-safe CLI (`claude`, `codex`, or `agy`).",
        ))

    # 3. control-plane/decision-router
    effective_mode = local.router_status.get("effective_mode", "local-deterministic")
    desired_mode = router_spec["mode"]
    if desired_mode == "local-deterministic":
        components.append(_component(
            "control-plane", "decision-router", "1/1", "Ready", "LocalDeterministic",
            f"mode={effective_mode} (matches desired local-deterministic)",
            condition_type="DecisionRouterReady",
        ))
    elif local.router_status.get("remote_ready"):
        components.append(_component(
            "control-plane", "decision-router", "1/1", "Ready", "RemoteRouterReady",
            f"mode={effective_mode} endpoint={local.router_status.get('resolved_endpoint')}",
            condition_type="DecisionRouterReady",
        ))
    else:
        blockers = local.router_status.get("remote_blockers") or ["remote router not ready"]
        components.append(_component(
            "control-plane", "decision-router", "0/1", "Degraded", "RemoteRouterBlocked",
            "; ".join(blockers),
            condition_type="DecisionRouterReady",
            remediation="Set spec.router.mode=local-deterministic (or run `scripts/setup/agent_router.sh --enable-remote`).",
        ))

    # control-plane/vibe-trust (#931): Vibe loads project-local skills only from
    # folders trusted in ~/.vibe/trusted_folders.toml; T3 worktrees are not trusted.
    trust = local.vibe_trust
    if trust is None:
        components.append(_component(
            "control-plane", "vibe-trust", "1/1", "Ready", "VibeNotInstalled",
            "Mistral Vibe is not installed; project-local skills are not in play.",
            condition_type="VibeTrustReady",
        ))
    elif trust.get("trusted"):
        components.append(_component(
            "control-plane", "vibe-trust", "1/1", "Ready", "TrustedFolder",
            f"{root} is trusted by {trust.get('trusted_folders_file')}; project skills load in Vibe.",
            condition_type="VibeTrustReady",
        ))
    else:
        detail = trust.get("error") or f"{root} is not listed there"
        components.append(_component(
            "control-plane", "vibe-trust", "0/1", "Degraded", "UntrustedFolder",
            f"Mistral Vibe is installed but this checkout is untrusted ({detail}); "
            "Vibe skips project-local skills (.vibe/skills/, .agents/skills/) here (#931).",
            condition_type="VibeTrustReady",
            action_class="one-way",
            remediation=f"Trust this folder in Mistral Vibe (add {root} to "
                        f"{trust.get('trusted_folders_file')}); repo scripts never edit that file.",
        ))

    # Fetch remote state if online.
    remote = None if offline else _extract_repo_remote_state(root, spec, gh_api, meta["defaultBranch"])
    def _remote_unavailable(namespace: str, name: str, condition_type: str, reason: str, detail: str) -> dict[str, Any]:
        return _component(
            namespace, name, "0/1", "Unknown", reason, detail,
            condition_type=condition_type,
        )

    if offline:
        for ns, name, ctype in (
            ("ci-runners", "agent-implement", "CIRunnersReady"),
            ("ci-runners", "merge-gate", "MergeGateReady"),
            ("ci-runners", "governance", "GovernanceEnforced"),
            ("observability", "web-monitor", "WebMonitorHealthy"),
            ("observability", "fault-intake", "FaultIntakeReady"),
            ("observability", "feedback-intake", "FeedbackIntakeReady"),
            ("observability", "audit", "AuditFresh"),
            ("delivery", "promote-channels", "ReleasePipelineReady"),
            ("delivery", "workflows", "WorkflowsClean"),
            ("delivery", "branch-ci", "BranchCIGreen"),
        ):
            components.append(_remote_unavailable(ns, name, ctype, "OfflineMode", "Skipped remote probe (--offline)."))
    else:
        assert remote is not None
        raw = remote["raw"]
        ok_sec, sec_payload, sec_err = raw["secrets"]
        ok_var, var_payload, var_err = raw["variables"]
        ok_br, br_payload, br_err = raw["branches"]
        ok_wf, wf_payload, wf_err = raw["workflows"]
        ok_rs, _, rs_err = raw["rulesets"]
        ok_repo, repo_payload, repo_err = raw["repo"]
        default_branch = (
            repo_payload.get("default_branch") or meta["defaultBranch"]
            if ok_repo and isinstance(repo_payload, dict)
            else meta["defaultBranch"]
        )

        secret_names = (
            {item["name"] for item in sec_payload.get("secrets", []) if isinstance(item, dict) and "name" in item}
            if ok_sec and isinstance(sec_payload, dict) else None
        )
        variables = (
            {item["name"]: str(item.get("value", "")) for item in var_payload.get("variables", []) if isinstance(item, dict) and "name" in item}
            if ok_var and isinstance(var_payload, dict) else None
        )
        branch_names = (
            {item["name"] for item in br_payload if isinstance(item, dict) and "name" in item}
            if ok_br and isinstance(br_payload, list) else None
        )

        # 4. ci-runners/agent-implement
        if secret_names is None:
            components.append(_remote_unavailable("ci-runners", "agent-implement", "CIRunnersReady", "GitHubAPIError", sec_err))
        else:
            auth_present = [s for s in ci["providerAuthSecretsAnyOf"] if s in secret_names]
            app_missing = [
                s for s in ci["agentAppSecretsAllOf"]
                if s not in secret_names and not (s == "AGENT_APP_ID" and (variables or {}).get(s))
            ]
            reasons: list[str] = []
            msgs: list[str] = []
            rems: list[str] = []
            if not auth_present:
                reasons.append("MissingHarnessSecrets")
                msgs.append(f"0/{len(ci['providerAuthSecretsAnyOf'])} provider auth secrets set")
                rems.append("Run one of scripts/human/agents/{login-claude-runner,sync-codex-runner,sync-antigravity-runner,sync-cursor-runner}.sh, "
                            "or scripts/secrets/rotate.py NAME for each registered harness secret in scripts/secrets/registry.toml")
            if app_missing:
                reasons.append("MissingAgentApp")
                msgs.append(f"missing {', '.join(app_missing)}")
                rems.append("Run scripts/human/github/create-agent-app.sh")
            if reasons:
                components.append(_component(
                    "ci-runners", "agent-implement", "0/1", "NotReady", ",".join(reasons),
                    "; ".join(msgs), condition_type="CIRunnersReady", action_class="secret",
                    remediation="; ".join(rems),
                ))
            else:
                components.append(_component(
                    "ci-runners", "agent-implement", "1/1", "Ready", "Configured",
                    f"Auth secrets: {', '.join(auth_present)}; Agent App configured.",
                    condition_type="CIRunnersReady",
                ))

        # 5. ci-runners/merge-gate
        if secret_names is None:
            components.append(_remote_unavailable("ci-runners", "merge-gate", "MergeGateReady", "GitHubAPIError", sec_err))
        else:
            release_app_missing = [
                name for name in ci["releaseGateAppSecretsAllOf"]
                if name not in secret_names and not (name == "RELEASE_GATE_APP_ID" and (variables or {}).get(name))
            ]
            ok_mg, mg_runs, _ = raw["merge_runs"]
            conclusion, run_id = _latest_run_conclusion(mg_runs) if ok_mg else (None, None)
            # The same resolvers the merge gate uses (#921); unknown when variables are unreadable.
            if variables is not None:
                # RISK_BYPASS defaults an unset AUTO_MERGE on, so read it first.
                bypass = parse_risk_bypass(variables.get(RISK_BYPASS_VAR))
                merge_state = auto_merge_state(variables.get(ci.get("autoMergeVar", AUTO_MERGE_VAR)),
                                               bypass is not None)
                review_value = variables.get(ci.get('agentReviewVar', AGENT_REVIEW_VAR))
                review_note = agent_review_state(review_value)
                review_pin = agent_review_pin(review_value)
                if review_pin["pin"]:
                    review_note += f" (pin: {review_pin['pin']})"
                elif review_pin["warning"]:
                    review_note += f" ({review_pin['warning']})"
                mode_note = f"auto-merge={merge_state}; agent-review={review_note}"
                if bypass is not None and merge_state == "off":
                    mode_note += (f"; {RISK_BYPASS_VAR}={bypass[0]};{bypass[1].isoformat()} active "
                                  f"while {AUTO_MERGE_VAR} is off")
            else:
                mode_note = "auto-merge=unknown; agent-review=unknown"
            if release_app_missing:
                components.append(_component(
                    "ci-runners", "merge-gate", "0/1", "NotReady", "MissingReleaseGateApp",
                    f"Missing Release-Gate App configuration: {', '.join(release_app_missing)}; {mode_note}.",
                    condition_type="MergeGateReady", action_class="secret",
                    remediation="Use the Release-Gate GitHub App entry in `./foodsavr doctor menu`.",
                ))
            elif conclusion in {"failure", "timed_out", "startup_failure"}:
                components.append(_component(
                    "ci-runners", "merge-gate", "0/1", "Failing", "WorkflowFailed",
                    f"Latest merge-gate run {run_id} ended with {conclusion}; {mode_note}.",
                    condition_type="MergeGateReady",
                    remediation=f"Inspect `gh run view {run_id} --log-failed`.",
                ))
            else:
                components.append(_component(
                    "ci-runners", "merge-gate", "1/1", "Ready", "Healthy",
                    f"Release-Gate App configured; latest run={conclusion or 'none'}; {mode_note}.",
                    condition_type="MergeGateReady",
                ))

        # 6. ci-runners/governance
        if not ok_rs:
            components.append(_remote_unavailable("ci-runners", "governance", "GovernanceEnforced", "GitHubAPIError", rs_err))
        else:
            checks_found: list[str] = []
            for rs in remote["ruleset_details"]:
                inc = rs.get("conditions", {}).get("ref_name", {}).get("include", [])
                if "~DEFAULT_BRANCH" not in inc and f"refs/heads/{default_branch}" not in inc:
                    continue
                for rule in rs.get("rules", []):
                    if rule.get("type") == "required_status_checks":
                        for entry in rule.get("parameters", {}).get("required_status_checks", []):
                            ctx = entry.get("context")
                            if isinstance(ctx, str):
                                checks_found.append(ctx)
            required_checks = default_branch_required_checks()
            missing_checks = [c for c in required_checks if c not in checks_found]
            unexpected_checks = sorted(set(checks_found) - set(required_checks))
            dupes = [c for c, count in Counter(checks_found).items() if count > 1] if gov.get("disallowDuplicateRequiredChecks", True) else []
            if missing_checks or unexpected_checks or dupes:
                parts: list[str] = []
                if missing_checks:
                    parts.append(f"missing required check(s): {', '.join(missing_checks)}")
                if unexpected_checks:
                    parts.append(f"unexpected required check(s): {', '.join(unexpected_checks)}")
                if dupes:
                    parts.append(f"duplicate required check(s): {', '.join(dupes)}")
                components.append(_component(
                    "ci-runners", "governance", "0/1", "Degraded", "RulesetDrift",
                    "; ".join(parts), condition_type="GovernanceEnforced", action_class="protected-write",
                    remediation=f"Update default-branch ({default_branch}) ruleset required status checks.",
                ))
            else:
                components.append(_component(
                    "ci-runners", "governance", "1/1", "Ready", "RulesetAligned",
                    f"Required checks enforced on {default_branch}: {', '.join(required_checks)}.",
                    condition_type="GovernanceEnforced",
                ))

        # 7. observability/web-monitor
        if variables is None:
            components.append(_remote_unavailable("observability", "web-monitor", "WebMonitorHealthy", "GitHubAPIError", var_err))
        else:
            auto_heal = variables.get(obs["autoHealVar"], "")
            ok_mon, mon_runs, mon_err = raw["monitor_runs"]
            if not ok_mon:
                components.append(_remote_unavailable("observability", "web-monitor", "WebMonitorHealthy", "GitHubAPIError", mon_err))
            else:
                # Web health observations: the scheduled web-monitor run and the
                # post-deploy probe job, which moved from web-monitor.yml into
                # release.yml (#496). The newest observation decides, so a later
                # post-deploy probe can fail or clear an earlier scheduled result.
                observations: list[tuple[dict[str, Any], str, str]] = []
                scheduled = _latest_matching_run(mon_runs, obs.get("webMonitorRunName"))
                if scheduled:
                    observations.append((scheduled, str(scheduled.get("conclusion") or scheduled.get("status")), "scheduled web-monitor run"))
                probe_run, probe_conclusion = _latest_probe_observation(
                    root, gh_api, raw.get("probe_runs"),
                    str(obs.get("postDeployProbeJob", "Probe live web app")))
                if probe_run:
                    observations.append((probe_run, probe_conclusion, "post-deploy probe"))
                if not observations:
                    components.append(_component(
                        "observability", "web-monitor", "0/1", "Unknown", "NoProbeRun",
                        f"No {obs['webMonitorWorkflow']} web-monitor or post-deploy probe run found within the search budget.",
                        condition_type="WebMonitorHealthy",
                        remediation="Check that the scheduled web-monitor operation and the release post-deploy probe still run.",
                    ))
                else:
                    latest_run, conclusion, kind = max(
                        observations,
                        key=lambda item: str(item[0].get("updated_at") or item[0].get("run_started_at") or item[0].get("created_at") or ""),
                    )
                    reasons: list[str] = []
                    msgs: list[str] = []
                    rem_items: list[dict[str, str]] = []
                    if conclusion in {"failure", "timed_out", "startup_failure"}:
                        reasons.append("LiveProbeFailed")
                        msgs.append(f"latest {kind} {latest_run.get('id')} ended with {conclusion}")
                        rem_items.append({"action_class": "revertable", "action": f"Inspect `gh run view {latest_run.get('id')} --log-failed` and triage filed heal issue"})
                    if auto_heal != "true":
                        reasons.append("AutoHealDisabled")
                        msgs.append(f"{obs['autoHealVar']}={auto_heal or 'unset'}")
                        rem_items.append({"action_class": "deploy", "action": "Run `./foodsavr setup monitoring` in a terminal to enable AUTO_HEAL_ENABLED"})
                    if reasons:
                        status = "Failing" if "LiveProbeFailed" in reasons else "Degraded"
                        components.append(_with_remediations(_component(
                            "observability", "web-monitor", "0/1", status, ",".join(reasons),
                            "; ".join(msgs), condition_type="WebMonitorHealthy",
                            action_class=next_action_class(rem_items),
                        ), rem_items))
                    else:
                        components.append(_component(
                            "observability", "web-monitor", "1/1", "Ready", "Healthy",
                            f"{obs['autoHealVar']}=true; latest {kind} {latest_run.get('id')} passed.",
                            condition_type="WebMonitorHealthy",
                        ))

        # 8. observability/fault-intake
        if variables is None:
            components.append(_remote_unavailable("observability", "fault-intake", "FaultIntakeReady", "GitHubAPIError", var_err))
        else:
            missing_wif = [v for v in obs["wifVarsAllOf"] if not variables.get(v)]
            poll_enabled = variables.get(obs["telemetryPollVar"], "")
            fork = bool(isinstance(repo_payload, dict) and repo_payload.get("fork"))
            if missing_wif:
                components.append(_component(
                    "observability", "fault-intake", "0/1", "NotReady", "MissingWIFVars",
                    f"Missing repo variable(s): {', '.join(missing_wif)} ({obs['telemetryPollVar']}={poll_enabled or 'unset'})",
                    condition_type="FaultIntakeReady", action_class="deploy",
                    remediation="Run `./foodsavr setup infra gcp --env test --apply` to restore the test environment's GCP WIF variables.",
                ))
            elif poll_enabled != "true":
                components.append(_component(
                    "observability", "fault-intake", "0/1", "Suspended", "TelemetryPollDisabled",
                    f"WIF configured, but {obs['telemetryPollVar']}={poll_enabled or 'unset'}.",
                    condition_type="FaultIntakeReady", action_class="deploy",
                    remediation="Run `./foodsavr setup monitoring` to enable TELEMETRY_POLL_ENABLED if pull polling is desired.",
                ))
            elif fork:
                components.append(_component(
                    "observability", "fault-intake", "0/1", "Suspended", "ForkDisabled",
                    "Scheduled fault-intake polling is disabled on a fork.",
                    condition_type="FaultIntakeReady",
                ))
            else:
                fault_wf = obs.get("faultIntakeWorkflow") or obs["webMonitorWorkflow"]
                fault_name = obs.get("faultIntakeRunName") or "Ops & Maintenance: fault-intake"
                auth_job = obs.get("faultIntakeAuthJob") or "Authenticate to Google Cloud for telemetry polling (WIF)"
                ok_fi, fi_runs, fi_err = raw["fault_intake_runs"]
                if not ok_fi:
                    components.append(_remote_unavailable("observability", "fault-intake", "FaultIntakeReady", "GitHubAPIError", fi_err))
                else:
                    poll_run = _latest_matching_run(fi_runs, fault_name)
                    if poll_run is None:
                        components.append(_component(
                            "observability", "fault-intake", "0/1", "Unknown", "NoPollRun",
                            f"No {fault_wf} run for '{fault_name}' found within the search budget.",
                            condition_type="FaultIntakeReady",
                            remediation="Check that TELEMETRY_POLL_ENABLED is true and the six-hour fault-intake schedule still runs.",
                        ))
                    else:
                        conclusion = poll_run.get("conclusion") or poll_run.get("status")
                        run_id = poll_run.get("id")
                        if conclusion in {"failure", "timed_out", "startup_failure"}:
                            ok_jobs, jobs_payload, _ = gh_api(root, f"repos/{{owner}}/{{repo}}/actions/runs/{run_id}/jobs?per_page=100")
                            auth_conclusion = _job_conclusion(jobs_payload, auth_job) if ok_jobs else None
                            auth_failed = auth_conclusion in {"failure", "timed_out", "startup_failure"}
                            reason = "AuthFailed" if auth_failed else "PollFailed"
                            detail = (
                                f"Latest {fault_name} run {run_id} failed authentication ({auth_job}={auth_conclusion})."
                                if auth_failed else
                                f"Latest {fault_name} run {run_id} ended with {conclusion}."
                            )
                            components.append(_component(
                                "observability", "fault-intake", "0/1", "Failing", reason, detail,
                                condition_type="FaultIntakeReady",
                                remediation=f"Inspect `gh run view {run_id} --log-failed`.",
                            ))
                        else:
                            components.append(_component(
                                "observability", "fault-intake", "1/1", "Ready", "Healthy",
                                f"WIF configured; latest {fault_name} run {run_id} {conclusion}.",
                                condition_type="FaultIntakeReady",
                            ))

        # 8b. observability/feedback-intake — opt-in feedback -> PR pipeline (#934); both
        # repo variables default off, so disabled/fork states are Suspended, not red.
        if variables is None:
            components.append(_remote_unavailable("observability", "feedback-intake", "FeedbackIntakeReady", "GitHubAPIError", var_err))
        else:
            fb_enabled = variables.get(obs.get("feedbackIntakeEnabledVar") or "FEEDBACK_INTAKE_ENABLED", "")
            auto_fb_pr = variables.get(obs.get("autoFeedbackPrVar") or "AUTO_FEEDBACK_PR_ENABLED", "")
            fork = bool(isinstance(repo_payload, dict) and repo_payload.get("fork"))
            if fb_enabled != "true":
                components.append(_component(
                    "observability", "feedback-intake", "0/1", "Suspended", "FeedbackIntakeDisabled",
                    f"{obs.get('feedbackIntakeEnabledVar') or 'FEEDBACK_INTAKE_ENABLED'}={fb_enabled or 'unset'} (opt-in, default off; {obs.get('autoFeedbackPrVar') or 'AUTO_FEEDBACK_PR_ENABLED'}={auto_fb_pr or 'unset'}).",
                    condition_type="FeedbackIntakeReady", action_class="deploy",
                    remediation="Set repository variables FEEDBACK_INTAKE_ENABLED=true (and AUTO_FEEDBACK_PR_ENABLED=true for automated PR dispatch) to enable the #934 pipeline.",
                ))
            elif fork:
                components.append(_component(
                    "observability", "feedback-intake", "0/1", "Suspended", "ForkDisabled",
                    "Scheduled feedback-intake is disabled on a fork.",
                    condition_type="FeedbackIntakeReady",
                ))
            else:
                missing_wif = [v for v in obs["wifVarsAllOf"] if not variables.get(v)]
                fb_wf = obs.get("faultIntakeWorkflow") or obs["webMonitorWorkflow"]
                fb_name = obs.get("feedbackIntakeRunName") or "Ops & Maintenance: feedback-intake"
                ok_fb, fb_runs, fb_err = raw["feedback_intake_runs"]
                if missing_wif:
                    components.append(_component(
                        "observability", "feedback-intake", "0/1", "NotReady", "MissingWIFVars",
                        f"Missing repo variable(s): {', '.join(missing_wif)}.",
                        condition_type="FeedbackIntakeReady", action_class="deploy",
                        remediation="Run `./foodsavr setup infra gcp --env test --apply` to provision the test environment's GCP WIF variables.",
                    ))
                elif not ok_fb:
                    components.append(_remote_unavailable("observability", "feedback-intake", "FeedbackIntakeReady", "GitHubAPIError", fb_err))
                else:
                    fb_run = _latest_matching_run(fb_runs, fb_name)
                    if fb_run is None:
                        components.append(_component(
                            "observability", "feedback-intake", "0/1", "Unknown", "NoIntakeRun",
                            f"No {fb_wf} run for '{fb_name}' found within the search budget.",
                            condition_type="FeedbackIntakeReady",
                            remediation="Check that FEEDBACK_INTAKE_ENABLED is true and the six-hour feedback-intake schedule still runs.",
                        ))
                    else:
                        conclusion = fb_run.get("conclusion") or fb_run.get("status")
                        run_id = fb_run.get("id")
                        if conclusion in {"failure", "timed_out", "startup_failure"}:
                            components.append(_component(
                                "observability", "feedback-intake", "0/1", "Failing", "IntakeFailed",
                                f"Latest {fb_name} run {run_id} ended with {conclusion}.",
                                condition_type="FeedbackIntakeReady",
                                remediation=f"Inspect `gh run view {run_id} --log-failed`.",
                            ))
                        else:
                            components.append(_component(
                                "observability", "feedback-intake", "1/1", "Ready", "Healthy",
                                f"{obs.get('feedbackIntakeEnabledVar') or 'FEEDBACK_INTAKE_ENABLED'}=true; latest {fb_name} run {run_id} {conclusion}.",
                                condition_type="FeedbackIntakeReady",
                            ))

        # 8c. observability/audit — published snapshot plus scheduled operation (#674, coordinates with #596 AuditFresh)
        fork = bool(isinstance(repo_payload, dict) and repo_payload.get("fork"))
        audit_wf = obs.get("auditWorkflow") or "agent-ops.yml"
        audit_name = obs.get("auditRunName") or "Agent Ops: audit"
        max_age_hours = obs.get("maxAuditAgeHours") if isinstance(obs.get("maxAuditAgeHours"), int) else 26
        wf_state = _workflow_state(wf_payload if ok_wf else None, audit_wf)
        if fork:
            components.append(_component(
                "observability", "audit", "0/1", "Suspended", "ForkDisabled",
                "Scheduled audit is disabled on a fork.",
                condition_type="AuditFresh",
            ))
        elif wf_state and wf_state.startswith("disabled"):
            components.append(_component(
                "observability", "audit", "0/1", "Suspended", "Disabled",
                f"{audit_wf} is {wf_state}.",
                condition_type="AuditFresh",
                remediation=f"Enable the {audit_wf} workflow on the default branch.",
            ))
        else:
            ok_hist, hist_payload, hist_err = raw["audit_history"]
            ok_au, au_runs, au_err = raw["audit_runs"]
            snapshot = _latest_snapshot(hist_payload) if ok_hist else None
            audit_run = _latest_matching_run(au_runs, audit_name) if ok_au else None
            run_conclusion = (audit_run.get("conclusion") or audit_run.get("status")) if audit_run else None
            if not ok_hist and not ok_au:
                components.append(_remote_unavailable(
                    "observability", "audit", "AuditFresh", "GitHubAPIError", hist_err or au_err,
                ))
            elif audit_run and run_conclusion in {"failure", "timed_out", "startup_failure"}:
                components.append(_component(
                    "observability", "audit", "0/1", "Failing", "Failed",
                    f"Latest {audit_name} run {audit_run.get('id')} ended with {run_conclusion}.",
                    condition_type="AuditFresh",
                    remediation=f"Inspect `gh run view {audit_run.get('id')} --log-failed`.",
                ))
            elif snapshot is None:
                components.append(_component(
                    "observability", "audit", "0/1", "Unknown", "Unknown",
                    f"No published snapshot on {obs.get('auditHistoryRef') or 'agent-audit-history'}:{obs.get('auditHistoryPath') or 'audits/history.jsonl'}.",
                    condition_type="AuditFresh",
                    remediation="Wait for the nightly audit to publish, or dispatch `./foodsavr agents audit`.",
                ))
            else:
                end = _parse_iso(snapshot.get("end") or snapshot.get("completed_at"))
                age_hours = ((now - end).total_seconds() / 3600) if end else None
                stale = age_hours is not None and age_hours > max_age_hours
                disposition = snapshot.get("status") or "unknown"
                if stale:
                    components.append(_component(
                        "observability", "audit", "0/1", "Degraded", "Stale",
                        f"Latest snapshot is {age_hours:.1f}h old (max {max_age_hours}h); disposition={disposition}.",
                        condition_type="AuditFresh",
                        remediation="Dispatch the audit operation or inspect why the nightly schedule skipped.",
                    ))
                elif disposition == "deferred":
                    components.append(_component(
                        "observability", "audit", "0/1", "Degraded", "Deferred",
                        "Latest published snapshot is deferred (below session/PR threshold).",
                        condition_type="AuditFresh",
                    ))
                elif disposition == "completed":
                    components.append(_component(
                        "observability", "audit", "1/1", "Ready", "Healthy",
                        f"Latest snapshot run {snapshot.get('run_id')} completed"
                        + (f" {age_hours:.1f}h ago" if age_hours is not None else "") + ".",
                        condition_type="AuditFresh",
                    ))
                else:
                    components.append(_component(
                        "observability", "audit", "0/1", "Unknown", "Unknown",
                        f"Latest snapshot disposition is {disposition!r}.",
                        condition_type="AuditFresh",
                    ))

        # 9. delivery/promote-channels
        topology = (variables or {}).get("RELEASE_TOPOLOGY")
        if variables is not None and not topology and ok_repo and isinstance(repo_payload, dict):
            repo_name = repo_payload.get("full_name", "")
            if repo_name:
                topology = "full-channels" if repo_name.casefold() == UPSTREAM_REPO.casefold() else "single"
        if branch_names is None or not topology:
            detail = br_err if branch_names is None else var_err or repo_err or "Release topology could not be determined."
            components.append(_remote_unavailable("delivery", "promote-channels", "ReleasePipelineReady", "GitHubAPIError", detail))
        elif topology not in TOPOLOGY_CHANNELS:
            components.append(_component(
                "delivery", "promote-channels", "0/1", "NotReady", "InvalidReleaseTopology",
                f"Unknown release topology: {topology!r}.",
                condition_type="ReleasePipelineReady", action_class="deploy",
                remediation=f"Set RELEASE_TOPOLOGY to one of: {', '.join(TOPOLOGY_CHANNELS)}.",
            ))
        else:
            required_branches = [default_branch, *TOPOLOGY_CHANNELS[topology]]
            missing_branches = [branch for branch in required_branches if branch not in branch_names]
            ok_pr, pr_runs, pr_err = raw["promote_runs"]
            promote_run = _latest_matching_run(pr_runs, delivery.get("promoteRunName")) if ok_pr else None
            conclusion = (promote_run.get("conclusion") or promote_run.get("status")) if promote_run else None
            run_id = promote_run.get("id") if promote_run else None
            if missing_branches:
                components.append(_component(
                    "delivery", "promote-channels", "0/1", "Failed", "MissingReleaseBranch",
                    f"Missing branch(es) on origin: {', '.join(missing_branches)} (latest promote run={conclusion or 'none'}).",
                    condition_type="ReleasePipelineReady", action_class="protected-write",
                    remediation=f"Create missing branch(es) on origin: {', '.join(missing_branches)}.",
                ))
            elif not ok_pr:
                components.append(_remote_unavailable("delivery", "promote-channels", "ReleasePipelineReady", "GitHubAPIError", pr_err))
            elif TOPOLOGY_CHANNELS[topology] and promote_run is None:
                components.append(_component(
                    "delivery", "promote-channels", "0/1", "Unknown", "NoPromoteRun",
                    f"No {delivery['promoteWorkflow']} run for '{delivery.get('promoteRunName', 'promotion')}' found within the search budget.",
                    condition_type="ReleasePipelineReady", action_class="deploy",
                    remediation="Run `./foodsavr deploy promote` or wait for the scheduled promotion so a promotion run exists.",
                ))
            elif TOPOLOGY_CHANNELS[topology] and conclusion in {"failure", "timed_out", "startup_failure"}:
                repair_pr = _find_open_channel_repair_pr(root, gh_api)
                if repair_pr is not None:
                    pr_num, pr_url = repair_pr
                    components.append(_component(
                        "delivery", "promote-channels", "0/1", "Degraded", "RepairInProgress",
                        f"Channel repair PR #{pr_num} is open ({pr_url}) while latest {delivery['promoteWorkflow']} run {run_id} ended with {conclusion}.",
                        condition_type="ReleasePipelineReady",
                        action_class="revertable",
                        remediation=f"Monitor repair PR {pr_url}.",
                    ))
                else:
                    components.append(_component(
                        "delivery", "promote-channels", "0/1", "Failed", "PromoteWorkflowFailed",
                        f"Latest {delivery['promoteWorkflow']} run {run_id} ended with {conclusion}.",
                        condition_type="ReleasePipelineReady",
                        remediation=f"Inspect `gh run view {run_id} --log-failed`.",
                    ))
            else:
                daily_fail = None
                if "daily" in TOPOLOGY_CHANNELS.get(topology, {}) and "daily" in (branch_names or []):
                    ok_daily, daily_runs, _ = raw.get("branch_runs:daily", (False, None, ""))
                    if ok_daily:
                        wanted = delivery.get("dailyValidationWorkflow") or "Pull Request"
                        for name, run in latest_branch_runs(daily_runs, wf_payload):
                            if name == wanted and run.get("conclusion") in BRANCH_CI_RED:
                                daily_fail = run
                                break
                if daily_fail:
                    repair_pr = _find_open_channel_repair_pr(root, gh_api)
                    if repair_pr is not None:
                        pr_num, pr_url = repair_pr
                        components.append(_component(
                            "delivery", "promote-channels", "0/1", "Degraded", "RepairInProgress",
                            f"Channel repair PR #{pr_num} is open ({pr_url}) while required daily validation failed on run {daily_fail.get('id')}.",
                            condition_type="ReleasePipelineReady",
                            action_class="revertable",
                            remediation=f"Monitor repair PR {pr_url}.",
                        ))
                    else:
                        components.append(_component(
                            "delivery", "promote-channels", "0/1", "Failed", "DailyValidationFailed",
                            f"Required daily validation failed on run {daily_fail.get('id')} even though promotion "
                            f"ended with {conclusion or 'none'}.",
                            condition_type="ReleasePipelineReady",
                            remediation=f"Inspect `gh run view {daily_fail.get('id')} --log-failed`.",
                        ))
                else:
                    components.append(_component(
                        "delivery", "promote-channels", "1/1", "Ready", "Healthy",
                        f"All {topology} topology branches exist; latest run={conclusion or 'none'}.",
                        condition_type="ReleasePipelineReady",
                    ))

        # 11. delivery/workflows (orphaned active GitHub Actions workflows)
        orphans: dict[int, str] = {}
        workflow_error = ""
        if delivery.get("detectOrphanedWorkflows", True):
            ok_tree, tree_payload, tree_err = raw["default_tree"]
            if not ok_wf or not ok_tree:
                workflow_error = wf_err or tree_err or "GitHub workflow data unavailable."
            else:
                try:
                    orphans = active_orphaned_workflows(wf_payload, tree_payload)
                except ValueError as error:
                    workflow_error = str(error)
        if workflow_error:
            components.append(_remote_unavailable("delivery", "workflows", "WorkflowsClean", "GitHubAPIError", workflow_error))
        elif orphans:
            names = ", ".join(f"{name} (id {wid})" for wid, name in orphans.items())
            components.append(_component(
                "delivery", "workflows", "0/1", "Degraded", "OrphanedActiveWorkflows",
                f"Active workflows missing from the default branch: {names}",
                condition_type="WorkflowsClean",
                remediation=f"Run `{DISABLE_ORPHANED_COMMAND}`.",
            ))
        else:
            components.append(_component(
                "delivery", "workflows", "1/1", "Ready", "Healthy",
                "All active repository workflow files exist on the default branch.",
                condition_type="WorkflowsClean",
            ))

        # 12. delivery/branch-ci: latest run of each active workflow on each long-lived branch (#635)
        ci_branches = [default_branch, *TOPOLOGY_CHANNELS.get(topology or "", {})]
        if branch_names is not None:
            ci_branches = [b for b in ci_branches if b in branch_names]
        fetch_errors = [
            raw.get(f"branch_runs:{b}", (False, None, f"{b} runs not fetched"))[2]
            for b in ci_branches
            if not raw.get(f"branch_runs:{b}", (False, None, ""))[0]
        ]
        if not ok_wf or fetch_errors:
            components.append(_remote_unavailable(
                "delivery", "branch-ci", "BranchCIGreen", "GitHubAPIError", wf_err or "; ".join(fetch_errors),
            ))
        else:
            red: list[tuple[str, str, dict[str, Any]]] = []
            observed = 0
            for branch in ci_branches:
                for workflow, run in latest_branch_runs(raw[f"branch_runs:{branch}"][1], wf_payload):
                    observed += 1
                    if run.get("conclusion") in BRANCH_CI_RED:
                        red.append((branch, workflow, run))
            if red:
                green_branches = len(ci_branches) - len({b for b, _, _ in red})
                rem_items = [
                    {
                        "action_class": "revertable",
                        "action": f"Fix the red `{w}` run on `{b}`: {r.get('html_url') or r.get('id')} "
                                  f"(`gh run view {r.get('id')} --log-failed`).",
                    }
                    for b, w, r in red
                ]
                components.append(_with_remediations(_component(
                    "delivery", "branch-ci", f"{green_branches}/{len(ci_branches)}", "Failed", "BranchCIRed",
                    "; ".join(f"{b}: {w} run {r.get('id')} {r.get('conclusion')}" for b, w, r in red),
                    condition_type="BranchCIGreen",
                ), rem_items))
            else:
                components.append(_component(
                    "delivery", "branch-ci", f"{len(ci_branches)}/{len(ci_branches)}", "Ready", "Healthy",
                    f"Latest workflow runs are green on {', '.join(ci_branches)} ({observed} workflow run(s)).",
                    condition_type="BranchCIGreen",
                ))

    evaluated = [c for c in components if c["status"] != "Unknown"] if offline else components
    ready_count = sum(1 for c in components if c["status"] == "Ready")
    total_count = len(components)
    eval_ready = sum(1 for c in evaluated if c["status"] == "Ready")
    if evaluated and eval_ready == len(evaluated):
        phase = "Ready"
    elif any(c["status"] in {"NotReady", "Failed", "Failing"} for c in evaluated):
        phase = "NotReady"
    else:
        phase = "Degraded"

    conditions = [
        {
            "type": c["conditionType"],
            "status": "True" if c["status"] == "Ready" else ("Unknown" if c["status"] == "Unknown" else "False"),
            "reason": c["reason"],
            "message": c["message"],
            "owner": c["owner"],
            "remediation": c["remediation"],
        }
        for c in components
    ]
    reconcile: dict[str, list[dict[str, str]]] = {"owner": [], "agent": []}
    for c in components:
        if c["status"] in {"Ready", "Unknown"}:
            continue
        if c.get("remediations"):
            for item in c["remediations"]:
                bucket_key = owner_for(item["action_class"])
                reconcile[bucket_key].append({
                    "component": f"{c['namespace']}/{c['name']}",
                    "reason": c["reason"],
                    "action": item["action"],
                })
        elif c.get("remediation"):
            reconcile[c["owner"]].append({
                "component": f"{c['namespace']}/{c['name']}",
                "reason": c["reason"],
                "action": c["remediation"],
            })

    return {
        "apiVersion": API_VERSION,
        "kind": KIND,
        "metadata": meta,
        "spec": spec,
        "status": {
            "phase": phase,
            "ready": f"{ready_count}/{total_count}",
            "offline": offline,
            "observedAt": now.astimezone(timezone.utc).isoformat(timespec="seconds"),
            "components": components,
            "conditions": conditions,
            "reconcile": reconcile,
        },
    }


def render_summary(report: dict[str, Any], *, namespace: str | None = None) -> str:
    status = report["status"]
    components = [
        component for component in status["components"]
        if component["reason"] != "OfflineMode" and (namespace is None or component["namespace"] == namespace)
    ]
    lines = [f"Agents for {report['metadata']['name']}" + (" (offline)" if status["offline"] else "")]
    ready = [component["name"] for component in components if component["status"] == "Ready"]
    if ready:
        lines.append("Working: " + ", ".join(ready))
    for component in components:
        if component["status"] == "Ready":
            continue
        action = component["remediation"] or next(
            (item["action"] for item in component.get("remediations", [])), None,
        )
        detail = " ".join(component["message"].split())
        state = {"NotReady": "unavailable"}.get(component["status"], component["status"].lower())
        lines.append(f"  {component['name']} — {state}. {detail}" + (f" {action}" if action else ""))
    if review := status.get("agent_review"):
        note = f"Agent review: {review['state']}"
        if review.get("pin"):
            note += f" (pin: {review['pin']}"
            note += f" BYPASSED: {review.get('bypass_reason') or 'no headroom'})" if review.get("bypassed") else ")"
        if review.get("warning"):
            note += f" — warning: {' '.join(review['warning'].split())}"
        lines.append(note)
    if "quotas" in status:
        quotas = status["quotas"]
        lines.append("Quota")
        for name in (*status["provider_order"], *(name for name in quotas if name not in status["provider_order"])):
            quota = quotas[name]
            if quota["status"] == "ok" and quota["min_remaining_percent"] is not None:
                detail = f"{quota['min_remaining_percent']:g}% remaining"
                if quota["exhausted"]:
                    detail += " (paused until reset)"
            elif quota["status"] == "unmetered":
                detail = "API key, subscription quota unavailable"
            else:
                detail = "unknown"
                if quota.get("error"):
                    detail += f". {' '.join(quota['error'].split())}"
            lines.append(f"  {name} — {detail}")
    if telemetry := status.get("telemetry_24h"):
        lines.append(render_telemetry(telemetry))
    activity = status.get("activity", [])
    lines.append("Recent activity" if activity else "No recent agent activity.")
    for entry in activity:
        detail = " ".join(entry.get("detail", "").split())
        task = " ".join(entry["task"].split())
        lines.append(f"  {task} — {entry['state']}" + (f". {detail}" if detail else ""))
    return "\n".join(lines)


def render_telemetry(summary: dict[str, Any]) -> str:
    """One line from the last 24h of local telemetry (`agentctl stats` has the full report)."""
    parts = [f"{summary['runs']} runs", f"{summary['exhausted_5h']} 5h-limit hits",
             f"{summary['exhausted_weekly']} weekly-limit hits"]
    if summary.get("quota_wait_ms"):
        parts.append(f"{summary['quota_wait_ms'] / 1000:g}s quota wait")
    if top := summary.get("top_operation"):
        parts.append(f"most time in {top['operation']} ({top['share'] * 100:.0f}%)")
    return "Telemetry (24h): " + ", ".join(parts) + "."


def render_table(report: dict[str, Any], *, wide: bool = False, namespace: str | None = None) -> str:
    """Render an AgentSystem report in compact kubectl-style columns."""
    components = report["status"]["components"]
    if namespace:
        components = [c for c in components if c["namespace"] == namespace]

    headers = ["NAMESPACE", "NAME", "READY", "STATUS", "REASON"]
    if wide:
        headers.append("MESSAGE")
    rows = [
        [c["namespace"], c["name"], c["ready"], c["status"], c["reason"], *([c["message"]] if wide else [])]
        for c in components
    ]
    widths = [max(len(headers[i]), *(len(r[i]) for r in rows)) if rows else len(headers[i]) for i in range(len(headers))]

    lines = [
        f"{report['kind']}/{report['metadata']['name']}  phase={report['status']['phase']}  ready={report['status']['ready']}"
        + ("  (offline)" if report["status"]["offline"] else ""),
        "",
        "  ".join(headers[i].ljust(widths[i]) for i in range(len(headers))).rstrip(),
    ]
    for row in rows:
        lines.append("  ".join(row[i].ljust(widths[i]) for i in range(len(headers))).rstrip())

    unhealthy = [c for c in components if c["status"] != "Ready" and c["reason"] != "OfflineMode"]
    if unhealthy:
        lines.append("")
        lines.append("Conditions (not ready):")
        for c in unhealthy:
            cond_state = "Unknown" if c["status"] == "Unknown" else "False"
            lines.append(f"  - {c['conditionType']}={cond_state} ({c['reason']}): {c['message']}")

    reconcile = report["status"]["reconcile"]
    owner_steps = [r for r in reconcile["owner"] if not namespace or r["component"].startswith(f"{namespace}/")]
    agent_steps = [r for r in reconcile["agent"] if not namespace or r["component"].startswith(f"{namespace}/")]
    if owner_steps or agent_steps:
        lines.append("")
        lines.append("Reconcile:")
        for step in owner_steps:
            lines.append(f"  [owner] {step['component']}: {step['action']}")
        for step in agent_steps:
            lines.append(f"  [agent] {step['component']}: {step['action']}")
    return "\n".join(lines)
