#!/usr/bin/env python3
"""Tests for Kubernetes-style declarative AgentSystem manifest and `agentctl status`."""

from __future__ import annotations

import base64
import copy
import json
import subprocess
import sys
import tempfile
import unittest
import unittest.mock
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/agents"))

import system_status as ss  # noqa: E402

MANIFEST_PATH = ROOT / ".agents/system.json"
CLI = ROOT / "scripts/agents/agentctl"
LIVE_RULESET = Path(__file__).with_name("fixtures") / "default-branch-ruleset-25301211.json"


def _load_repo_manifest() -> dict[str, Any]:
    return json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))


def _healthy_local() -> ss.LocalSnapshot:
    return ss.LocalSnapshot(
        manifest_errors=[],
        skills_errors=[],
        log_errors=[],
        hooks_installed=True,
        hooks_path=".githooks",
        providers_read_only={
            "claude": {"policy_safe": True},
            "codex": {"policy_safe": True},
            "vibe": {"policy_safe": False},
        },
        providers_write={
            "claude": {"policy_safe": True},
            "codex": {"policy_safe": True},
            "vibe": {"policy_safe": False},
        },
        router_status={
            "effective_mode": "local-deterministic",
            "remote_ready": False,
            "remote_blockers": ["remote disabled"],
        },
    )


def _healthy_gh_api(root: Path, endpoint: str) -> tuple[bool, Any, str]:
    if endpoint.startswith("repos/{owner}/{repo}/actions/secrets"):
        return True, {
            "secrets": [
                {"name": "CLAUDE_CODE_OAUTH_TOKEN"},
                {"name": "AGENT_APP_PRIVATE_KEY"},
                {"name": "RELEASE_GATE_APP_PRIVATE_KEY"},
            ]
        }, ""
    if endpoint.startswith("repos/{owner}/{repo}/actions/variables"):
        return True, {
            "variables": [
                {"name": "AGENT_APP_ID", "value": "1"},
                {"name": "RELEASE_GATE_APP_ID", "value": "2"},
                {"name": "RELEASE_TOPOLOGY", "value": "full-channels"},
                {"name": "AUTO_HEAL_ENABLED", "value": "true"},
                {"name": "TELEMETRY_POLL_ENABLED", "value": "true"},
                # Opt-in feedback -> PR pipeline (#934).
                {"name": "FEEDBACK_INTAKE_ENABLED", "value": "true"},
                {"name": "AUTO_FEEDBACK_PR_ENABLED", "value": "true"},
                # Fault intake polls the test environment with its own credentials (#489).
                {"name": "GCP_WORKLOAD_IDENTITY_PROVIDER_TEST", "value": "projects/1/locations/global/workloadIdentityPools/gh"},
                {"name": "GCP_TELEMETRY_SERVICE_ACCOUNT_TEST", "value": "telemetry@proj-test.iam.gserviceaccount.com"},
            ]
        }, ""
    if endpoint.startswith("repos/{owner}/{repo}/branches"):
        return True, [{"name": b} for b in ("develop", "daily", "weekly", "stable")], ""
    if endpoint == "repos/{owner}/{repo}":
        return True, {"full_name": "JoachimTislov/foodsavr", "default_branch": "develop"}, ""
    if endpoint.startswith("repos/{owner}/{repo}/git/trees/"):
        return True, {"truncated": False, "tree": [
            {"path": ".github/workflows/ci.yml", "type": "blob"},
            {"path": ".github/workflows/agent-ops.yml", "type": "blob"},
            {"path": ".github/workflows/ops-maintenance.yml", "type": "blob"},
            {"path": ".github/workflows/release.yml", "type": "blob"},
            {"path": ".github/workflows/pull-request.yml", "type": "blob"},
        ]}, ""
    if endpoint.startswith("repos/{owner}/{repo}/actions/workflows?"):
        return True, {"workflows": [
            {"id": 1, "name": "CI", "state": "active", "path": ".github/workflows/ci.yml"},
            {"id": 2, "name": "Agent Ops", "state": "active", "path": ".github/workflows/agent-ops.yml"},
            {"id": 3, "name": "Ops & Maintenance", "state": "active", "path": ".github/workflows/ops-maintenance.yml"},
            {"id": 12, "name": "Release", "state": "active", "path": ".github/workflows/release.yml"},
            {"id": 11, "name": "Pull Request", "state": "active", "path": ".github/workflows/pull-request.yml"},
        ]}, ""
    if endpoint.startswith("repos/{owner}/{repo}/rulesets?"):
        return True, [{"id": 25301211, "enforcement": "active"}], ""
    if endpoint == "repos/{owner}/{repo}/rulesets/25301211":
        return True, json.loads(LIVE_RULESET.read_text(encoding="utf-8")), ""
    if "contents/audits/history.jsonl" in endpoint:
        snapshot = {
            "run_id": "9100",
            "status": "completed",
            "start": datetime.now(timezone.utc).isoformat(),
            "end": datetime.now(timezone.utc).isoformat(),
        }
        payload = (json.dumps(snapshot) + "\n").encode("utf-8")
        return True, {"encoding": "base64", "content": base64.b64encode(payload).decode("ascii")}, ""
    if "agent-ops.yml/runs" in endpoint:
        return True, {"workflow_runs": [{"id": 9100, "conclusion": "success", "status": "completed",
                                          "display_title": "Agent Ops: audit"}]}, ""
    if "ops-maintenance.yml/runs" in endpoint:
        return True, {"workflow_runs": [
            {"id": 9200, "conclusion": "success", "status": "completed",
             "display_title": "Ops & Maintenance: fault-intake"},
            {"id": 9210, "conclusion": "success", "status": "completed",
             "display_title": "Ops & Maintenance: feedback-intake"},
            {"id": 9001, "conclusion": "success", "status": "completed",
             "display_title": "Ops & Maintenance: web-monitor"},
        ]}, ""
    if "release.yml/runs" in endpoint:
        return True, {"workflow_runs": [{"id": 9001, "conclusion": "success", "status": "completed",
                                          "display_title": "Release: promote"}]}, ""
    if "/runs?" in endpoint:
        return True, {"workflow_runs": [{"id": 9001, "conclusion": "success", "status": "completed",
                                          "display_title": "Release: promote, Ops & Maintenance: web-monitor"}]}, ""
    return False, None, f"unexpected endpoint {endpoint}"


class TestSystemManifestValidation(unittest.TestCase):
    def test_repo_manifest_is_valid(self) -> None:
        manifest = _load_repo_manifest()
        self.assertEqual(ss.validate_system_manifest(manifest, MANIFEST_PATH), [])
        self.assertNotIn("MERGE_GATE_TOKEN", json.dumps(manifest))
        self.assertNotIn("requiredBranches", manifest["spec"]["delivery"])

    def test_provider_auth_secrets_cover_every_review_credential(self) -> None:
        # #945: every harness credential named in CI_REVIEW_CREDENTIALS is gated in the manifest.
        import pr_review  # noqa: PLC0415

        manifest = _load_repo_manifest()
        gated = set(manifest["spec"]["ciRunners"]["providerAuthSecretsAnyOf"])
        for harness, secret in pr_review.CI_REVIEW_CREDENTIALS.items():
            primary = secret.split()[0].split(" or ")[0]
            self.assertIn(primary, gated, harness)
        self.assertIn("OPENCODE_AUTH_JSON_B64", gated)
        self.assertIn("VIBE_API_KEY", gated)
        self.assertIn("COPILOT_GITHUB_TOKEN", gated)

    def test_rejects_bad_api_version_kind_and_unknown_fields(self) -> None:
        bad = _load_repo_manifest()
        bad["apiVersion"] = "v1"
        bad["kind"] = "Deployment"
        bad["extra"] = True
        bad["metadata"]["unexpected"] = "x"
        bad["spec"]["unknownSection"] = {}
        bad["spec"]["controlPlane"]["minPolicySafeProviders"] = True  # bool must fail int check
        bad["spec"]["router"]["mode"] = "hybrid"
        errors = ss.validate_system_manifest(bad, "bad.json")
        joined = "\n".join(errors)
        self.assertIn("apiVersion", joined)
        self.assertIn("kind", joined)
        self.assertIn("unknown top-level field extra", joined)
        self.assertIn("unknown metadata field unexpected", joined)
        self.assertIn("unknown spec section unknownSection", joined)
        self.assertIn("minPolicySafeProviders", joined)
        self.assertIn("spec.router.mode", joined)

    def test_rejects_non_object_manifest(self) -> None:
        errors = ss.validate_system_manifest([], "list.json")
        self.assertEqual(len(errors), 1)
        self.assertIn("JSON object", errors[0])


class TestObserveAgentSystem(unittest.TestCase):
    def test_all_healthy_remote_and_local(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)

            report = ss.observe_agent_system(
                root,
                _load_repo_manifest(),
                _healthy_local(),
                offline=False,
                gh_api=_healthy_gh_api,
            )
            self.assertEqual(report["apiVersion"], ss.API_VERSION)
            self.assertEqual(report["kind"], ss.KIND)
            components = {component["name"]: component for component in report["status"]["components"]}
            self.assertEqual(components["governance"]["reason"], "RulesetAligned")
            self.assertEqual(components["merge-gate"]["status"], "Ready")
            self.assertEqual(components["agent-implement"]["status"], "Ready")
            self.assertEqual(components["promote-channels"]["status"], "Ready")
            self.assertEqual(report["status"]["phase"], "Ready")
            self.assertEqual(report["status"]["ready"], "14/14")
            self.assertEqual(report["status"]["reconcile"], {"owner": [], "agent": []})
            self.assertEqual(components["feedback-intake"]["status"], "Ready")
            table = ss.render_table(report)
            self.assertIn("AgentSystem/foodsavr  phase=Ready  ready=14/14", table)
            self.assertNotIn("Conditions (not ready):", table)
            self.assertNotIn("Reconcile:", table)

    def test_offline_mode_reports_ready_when_local_healthy_and_hides_offline_noise(self) -> None:
        report = ss.observe_agent_system(
            ROOT,
            _load_repo_manifest(),
            _healthy_local(),
            offline=True,
        )
        self.assertEqual(report["status"]["phase"], "Ready")
        self.assertEqual(report["status"]["ready"], "4/14")
        self.assertTrue(report["status"]["offline"])
        remote_comps = [c for c in report["status"]["components"] if c["namespace"] != "control-plane"]
        self.assertTrue(all(c["status"] == "Unknown" and c["reason"] == "OfflineMode" for c in remote_comps))
        table = ss.render_table(report)
        self.assertIn("(offline)", table)
        self.assertNotIn("Conditions (not ready):", table)
        self.assertNotIn("Reconcile:", table)

    def test_local_degraded_control_plane_and_remote_router_blocked(self) -> None:
        manifest = _load_repo_manifest()
        manifest["spec"]["router"]["mode"] = "remote"
        local = _healthy_local()
        local.manifest_errors = ["broken manifest"]
        local.hooks_installed = False
        local.providers_write = {"claude": {"policy_safe": False}}

        report = ss.observe_agent_system(ROOT, manifest, local, offline=True)
        self.assertEqual(report["status"]["phase"], "NotReady")
        by_name = {c["name"]: c for c in report["status"]["components"]}
        self.assertEqual(by_name["agentctl"]["reason"], "LocalIntegrityFailed")
        self.assertEqual(by_name["providers"]["reason"], "InsufficientSafeProviders")
        self.assertEqual(by_name["decision-router"]["reason"], "RemoteRouterBlocked")
        table = ss.render_table(report, namespace="control-plane", wide=True)
        self.assertIn("MESSAGE", table)
        self.assertIn("Conditions (not ready):", table)
        self.assertIn("[agent] control-plane/agentctl:", table)
        self.assertIn("[agent] control-plane/providers:", table)
        self.assertIn("[agent] control-plane/decision-router:", table)
        self.assertNotIn("ci-runners", table)

    def test_web_monitor_searches_pages_and_reports_unknown_when_no_probe_exists(self) -> None:
        # 30 unrelated operations must not hide the web-monitor run, and an exhausted
        # search must report Unknown, never Healthy (#531).
        label_runs = [{"id": 9000 + i, "conclusion": "success", "status": "completed",
                       "display_title": f"Ops & Maintenance: labels #{i}"} for i in range(30, 0, -1)]

        for second_page, expected_reason, expected_status in (
            ({"workflow_runs": [{"id": 7001, "conclusion": "failure", "status": "completed",
                                 "display_title": "Ops & Maintenance: web-monitor"}]},
             "LiveProbeFailed", "Failing"),
            ({"workflow_runs": []}, "NoProbeRun", "Unknown"),
        ):
            with self.subTest(expected_reason=expected_reason):

                def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
                    if "ops-maintenance.yml/runs" in endpoint:
                        if "&page=2" in endpoint:
                            return True, second_page, ""
                        return True, {"workflow_runs": label_runs}, ""
                    return _healthy_gh_api(root, endpoint)

                report = ss.observe_agent_system(
                    ROOT, _load_repo_manifest(), _healthy_local(),
                    gh_api=gh,
                )
                component = next(c for c in report["status"]["components"] if c["name"] == "web-monitor")
                self.assertEqual(component["reason"], expected_reason)
                self.assertEqual(component["status"], expected_status)

    def test_post_deploy_probe_supersedes_the_scheduled_observation(self) -> None:
        # The probe moved from web-monitor.yml into release.yml's `Probe live web app`
        # job (#496): its job result, not the Release run conclusion, decides when it
        # is the newest observation.
        scheduled = {"id": 6100, "status": "completed", "run_started_at": "2026-11-24T01:00:00Z",
                     "updated_at": "2026-11-24T01:30:00Z",
                     "display_title": "Ops & Maintenance: web-monitor"}
        probe_run = {"id": 6200, "conclusion": "success", "status": "completed",
                     "run_started_at": "2026-11-24T02:00:00Z", "updated_at": "2026-11-24T02:40:00Z",
                     "display_title": "Release: push stable"}

        for scheduled_conclusion, probe_conclusion, expected in (
            ("success", "failure", ("Failing", "LiveProbeFailed")),
            ("failure", "success", ("Ready", "Healthy")),
            ("failure", None, ("Failing", "LiveProbeFailed")),  # No probe job ran: scheduled decides.
        ):
            with self.subTest(scheduled=scheduled_conclusion, probe=probe_conclusion):

                def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
                    if "/actions/runs/6200/jobs" in endpoint:
                        jobs = [] if probe_conclusion is None else [
                            {"name": "Probe live web app", "conclusion": probe_conclusion},
                        ]
                        return True, {"jobs": jobs}, ""
                    if "ops-maintenance.yml/runs" in endpoint:
                        run = dict(scheduled, conclusion=scheduled_conclusion)
                        return True, {"workflow_runs": [run]}, ""
                    if "release.yml/runs" in endpoint and "&page=" not in endpoint:
                        return True, {"workflow_runs": [probe_run]}, ""
                    return _healthy_gh_api(root, endpoint)

                report = ss.observe_agent_system(
                    ROOT, _load_repo_manifest(), _healthy_local(),
                    gh_api=gh,
                )
                component = next(c for c in report["status"]["components"] if c["name"] == "web-monitor")
                self.assertEqual((component["status"], component["reason"]), expected)

    def test_missing_promote_run_reports_unknown_not_healthy(self) -> None:
        # Unrelated Release operations must not stand in for a promotion, and their
        # hiding one must not read as healthy (#531).
        def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if "release.yml/runs" in endpoint and "&page=" in endpoint:
                return True, {"workflow_runs": [
                    {"id": 8888, "conclusion": "success", "status": "completed",
                     "display_title": "Release: push stable"}]}, ""
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(
            ROOT, _load_repo_manifest(), _healthy_local(),
            gh_api=gh,
        )
        component = next(c for c in report["status"]["components"] if c["name"] == "promote-channels")
        self.assertEqual(component["status"], "Unknown")
        self.assertEqual(component["reason"], "NoPromoteRun")

    def test_unhealthy_remote_matrix_and_split_owner_agent_remediation(self) -> None:
        def unhealthy_gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if endpoint.startswith("repos/{owner}/{repo}/actions/secrets"):
                return True, {"secrets": []}, ""
            if endpoint.startswith("repos/{owner}/{repo}/actions/variables"):
                return True, {"variables": [{"name": "RELEASE_TOPOLOGY", "value": "full-channels"}]}, ""
            if endpoint.startswith("repos/{owner}/{repo}/branches"):
                return True, [{"name": "develop"}, {"name": "daily"}], ""
            if endpoint.startswith("repos/{owner}/{repo}/actions/workflows?"):
                return True, {
                    "workflows": [
                        {"id": 999, "state": "active", "path": ".github/workflows/deleted-orphan.yml"},
                    ]
                }, ""
            if endpoint.startswith("repos/{owner}/{repo}/rulesets?"):
                return True, [{"id": 7, "enforcement": "active"}], ""
            if endpoint == "repos/{owner}/{repo}/rulesets/7":
                return True, {
                    "id": 7,
                    "conditions": {"ref_name": {"include": ["~DEFAULT_BRANCH"]}},
                    "rules": [
                        {
                            "type": "required_status_checks",
                            "parameters": {
                                "required_status_checks": [
                                    {"context": "Decide whether to run CI"},
                                    {"context": "Check & Test"},
                                    {"context": "Detect changed areas"},
                                    {"context": "Detect changed areas"},
                                ]
                            },
                        }
                    ],
                }, ""
            if "ops-maintenance.yml/runs" in endpoint:
                # The newer label sync run is another operation; the probe run decides.
                return True, {"workflow_runs": [
                    {"id": 5556, "conclusion": "success", "display_title": "Ops & Maintenance: labels #7"},
                    {"id": 5555, "conclusion": "failure", "display_title": "Ops & Maintenance: web-monitor"},
                ]}, ""
            if "/runs?" in endpoint:
                return True, {"workflow_runs": [
                    {"id": 4445, "conclusion": "success", "display_title": "Release: push stable"},
                    {"id": 4444, "conclusion": "failure", "display_title": "Release: promote"},
                ]}, ""
            return _healthy_gh_api(root, endpoint)

        local = _healthy_local()

        with tempfile.TemporaryDirectory() as tmpdir:
            report = ss.observe_agent_system(
                Path(tmpdir),
                _load_repo_manifest(),
                local,
                offline=False,
                gh_api=unhealthy_gh,
            )

        self.assertEqual(report["status"]["phase"], "NotReady")
        self.assertEqual(report["status"]["ready"], "6/14")
        by_name = {c["name"]: c for c in report["status"]["components"]}
        self.assertEqual(by_name["agent-implement"]["reason"], "MissingHarnessSecrets,MissingAgentApp")
        self.assertEqual(by_name["merge-gate"]["reason"], "MissingReleaseGateApp")
        self.assertEqual(by_name["governance"]["reason"], "RulesetDrift")
        self.assertIn("Validation result", by_name["governance"]["message"])
        self.assertIn("Detect changed areas", by_name["governance"]["message"])
        self.assertEqual(by_name["web-monitor"]["reason"], "LiveProbeFailed,AutoHealDisabled")
        self.assertEqual(by_name["fault-intake"]["reason"], "MissingWIFVars")
        # The #934 pipeline is strictly opt-in: with FEEDBACK_INTAKE_ENABLED unset it
        # reports Suspended/FeedbackIntakeDisabled, never a failure.
        self.assertEqual((by_name["feedback-intake"]["status"], by_name["feedback-intake"]["reason"]),
                         ("Suspended", "FeedbackIntakeDisabled"))
        # Fault intake reads the _TEST WIF variables, restored by the test environment's infra step (#741).
        self.assertEqual(by_name["fault-intake"]["remediation"],
                         "Run `./foodsavr setup infra gcp --env test --apply` to restore the test environment's GCP WIF variables.")
        self.assertEqual(by_name["promote-channels"]["reason"], "MissingReleaseBranch")
        self.assertIn("Missing branch(es) on origin: weekly, stable (", by_name["promote-channels"]["message"])
        self.assertEqual(by_name["workflows"]["reason"], "OrphanedActiveWorkflows")

        # Verify web-monitor splits its two remediations between [agent] and [owner].
        owner_rems = report["status"]["reconcile"]["owner"]
        agent_rems = report["status"]["reconcile"]["agent"]
        self.assertTrue(any(r["component"] == "observability/web-monitor" and "AUTO_HEAL_ENABLED" in r["action"] for r in owner_rems))
        self.assertTrue(any(r["component"] == "observability/web-monitor" and "5555" in r["action"] for r in agent_rems))

        table = ss.render_table(report)
        self.assertIn("[owner] observability/web-monitor:", table)
        self.assertIn("[agent] observability/web-monitor:", table)

    def test_merge_gate_row_reports_the_switches(self) -> None:
        # #921: AUTO_MERGE and AGENT_REVIEW are reported; RISK_BYPASS defaults unset AUTO_MERGE on.
        cases = [
            ("unset-both", {}, "auto-merge=off; agent-review=off"),
            ("explicit", {"AUTO_MERGE": "true", "AGENT_REVIEW": "false"}, "auto-merge=on; agent-review=off"),
            ("bypass-default", {"RISK_BYPASS": "medium;2999-12-31"}, "auto-merge=defaulted-on; agent-review=off"),
            ("bypass-paused", {"RISK_BYPASS": "medium;2999-12-31", "AUTO_MERGE": "false"},
             "auto-merge=off; agent-review=off; RISK_BYPASS=medium;2999-12-31 active while AUTO_MERGE is off"),
        ]
        for name, variables_added, note in cases:
            with self.subTest(case=name):
                def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
                    ok, payload, error = _healthy_gh_api(root, endpoint)
                    if "/actions/variables?" in endpoint:
                        payload = {"variables": [
                            *payload["variables"],
                            *( {"name": key, "value": value} for key, value in variables_added.items() ),
                        ]}
                    return ok, payload, error

                report = ss.observe_agent_system(
                    ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh,
                )
                component = next(c for c in report["status"]["components"] if c["name"] == "merge-gate")
                self.assertEqual(component["status"], "Ready")
                self.assertIn(note, component["message"])

    def test_merge_gate_row_switches_are_unknown_without_variables(self) -> None:
        def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if "/actions/variables?" in endpoint:
                return False, None, "forbidden"
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(
            ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh,
        )
        component = next(c for c in report["status"]["components"] if c["name"] == "merge-gate")
        self.assertIn("auto-merge=unknown", component["message"])
        self.assertIn("agent-review=unknown", component["message"])

    def test_manifest_names_the_switches(self) -> None:
        manifest = _load_repo_manifest()
        self.assertEqual(manifest["spec"]["ciRunners"]["autoMergeVar"], "AUTO_MERGE")
        self.assertEqual(manifest["spec"]["ciRunners"]["agentReviewVar"], "AGENT_REVIEW")
        manifest["spec"]["ciRunners"]["autoMergeVar"] = ""
        self.assertIn("spec.ciRunners.autoMergeVar must be a non-empty string",
                      " ".join(ss.validate_system_manifest(manifest, "system.json")))

    def test_release_status_uses_the_active_topology(self) -> None:
        for topology, branches in (("single", ["develop"]), ("two-stage", ["develop", "stable"])):
            with self.subTest(topology=topology):
                def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
                    if "/actions/variables?" in endpoint:
                        ok, payload, error = _healthy_gh_api(root, endpoint)
                        for variable in payload["variables"]:
                            if variable["name"] == "RELEASE_TOPOLOGY":
                                variable["value"] = topology
                        return ok, payload, error
                    if "/branches?" in endpoint:
                        return True, [{"name": branch} for branch in branches], ""
                    return _healthy_gh_api(root, endpoint)

                report = ss.observe_agent_system(
                    ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh,
                )
                component = next(c for c in report["status"]["components"] if c["name"] == "promote-channels")
                self.assertEqual(component["status"], "Ready")

    def test_action_class_owner_mapping(self) -> None:
        self.assertEqual(ss.owner_for("revertable"), "agent")
        for action_class in ("billing", "secret", "deploy", "one-way", "protected-write"):
            self.assertEqual(ss.owner_for(action_class), "owner")

    def test_only_active_orphans_need_agent_action(self) -> None:
        for state, reason in (("active", "OrphanedActiveWorkflows"), ("disabled_manually", "Healthy")):
            with self.subTest(state=state):
                def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
                    if "/actions/workflows?" in endpoint:
                        return True, {"workflows": [{
                            "id": 234416953,
                            "name": "Flutter Analyze",
                            "path": ".github/workflows/flutter-analyze.yml",
                            "state": state,
                        }]}, ""
                    return _healthy_gh_api(root, endpoint)

                report = ss.observe_agent_system(
                    ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh,
                )
                component = next(c for c in report["status"]["components"] if c["name"] == "workflows")
                self.assertEqual(component["reason"], reason)
                owner_actions = report["status"]["reconcile"]["owner"]
                agent_actions = [a for a in report["status"]["reconcile"]["agent"] if a["component"] == "delivery/workflows"]
                if state == "active":
                    self.assertIn("Flutter Analyze", component["message"])
                    self.assertEqual(component["owner"], "agent")
                    self.assertEqual(owner_actions, [])
                    self.assertEqual(agent_actions, [{
                        "component": "delivery/workflows",
                        "reason": "OrphanedActiveWorkflows",
                        "action": f"Run `{ss.DISABLE_ORPHANED_COMMAND}`.",
                    }])
                    self.assertIn("agentctl workflow disable-orphaned --apply", agent_actions[0]["action"])
                    table = ss.render_table(report)
                    self.assertIn("[agent] delivery/workflows:", table)
                    self.assertNotIn("[owner] delivery/workflows:", table)
                else:
                    self.assertEqual(agent_actions, [])

    def branch_ci(self, runs_by_branch, workflows=None):
        """Observe delivery/branch-ci with per-branch run lists."""
        self.pages: list[tuple[str, int, int]] = []
        workflows = workflows or [
            {"id": 11, "name": "Pull Request", "state": "active", "path": ".github/workflows/ci.yml"},
            {"id": 12, "name": "Release", "state": "active", "path": ".github/workflows/ci.yml"},
        ]

        def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if "/actions/workflows?" in endpoint:
                return True, {"workflows": workflows}, ""
            if "/runs?branch=" in endpoint:
                workflow_id = int(endpoint.split("/actions/workflows/", 1)[1].split("/", 1)[0])
                branch = endpoint.split("branch=", 1)[1].split("&", 1)[0]
                runs = [r for r in runs_by_branch.get(branch, []) if r["workflow_id"] == workflow_id]
                page = int(endpoint.split("&page=", 1)[1].split("&", 1)[0])
                size = ss.BRANCH_CI_RUNS_PER_PAGE
                self.pages.append((branch, workflow_id, page))
                return True, {"workflow_runs": runs[(page - 1) * size:page * size]}, ""
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh)
        return next(c for c in report["status"]["components"] if c["name"] == "branch-ci"), report

    @staticmethod
    def wf_run(run_id, workflow_id, conclusion, event="push", status="completed"):
        return {"id": run_id, "workflow_id": workflow_id, "status": status, "conclusion": conclusion, "event": event,
                "html_url": f"https://github.com/JoachimTislov/foodsavr/actions/runs/{run_id}"}

    def test_branch_ci_reports_red_daily_and_links_the_run(self) -> None:
        # The state on November 29, 2026 (#620): Pull Request failed on daily and blocked Release.
        component, report = self.branch_ci({
            "develop": [self.wf_run(1, 12, "success")],
            "daily": [self.wf_run(46758508551, 12, "success"), self.wf_run(46758508673, 11, "failure")],
            "weekly": [self.wf_run(3, 11, "success")],
        })
        self.assertEqual((component["namespace"], component["status"], component["reason"]),
                         ("delivery", "Failed", "BranchCIRed"))
        self.assertIn("daily: Pull Request run 46758508673 failure", component["message"])
        # Only daily is red, so three of the four branches count as ready.
        self.assertEqual(component["ready"], "3/4")
        actions = [a for a in report["status"]["reconcile"]["agent"] if a["component"] == "delivery/branch-ci"]
        self.assertEqual(len(actions), 1)
        self.assertIn("https://github.com/JoachimTislov/foodsavr/actions/runs/46758508673", actions[0]["action"])
        self.assertEqual(report["status"]["phase"], "NotReady")

    def test_branch_ci_ready_when_latest_runs_are_green(self) -> None:
        component, _ = self.branch_ci({
            "daily": [self.wf_run(5, 11, "success"), self.wf_run(4, 11, "failure"), self.wf_run(6, 12, "neutral")],
        })
        self.assertEqual((component["status"], component["reason"]), ("Ready", "Healthy"))

    def test_branch_ci_pages_until_a_run_with_a_verdict(self) -> None:
        # A burst of issue-triggered runs pushes the latest scheduled run past the first page.
        size = ss.BRANCH_CI_RUNS_PER_PAGE
        noise = [self.wf_run(1000 + i, 11, "success", event="issues") for i in range(size + 5)]
        component, _ = self.branch_ci({"develop": [*noise, self.wf_run(9, 11, "failure", event="schedule")]})
        self.assertEqual(component["status"], "Failed")
        self.assertIn("develop: Pull Request run 9 failure", component["message"])
        self.assertIn(("develop", 11, 2), self.pages)
        self.assertNotIn(("develop", 11, 3), self.pages)
        # A workflow whose first page holds a verdict is read once.
        self.assertNotIn(("develop", 12, 2), self.pages)

    def test_branch_ci_judges_the_run_not_its_job_classes(self) -> None:
        # A red merge-gate run on develop (its jobs are advisory for merge readiness) still counts.
        workflows = [{"id": 13, "name": "Merge gate", "state": "active", "path": ".github/workflows/ci.yml"}]
        component, _ = self.branch_ci({"develop": [self.wf_run(7, 13, "failure", event="schedule")]}, workflows=workflows)
        self.assertEqual(component["status"], "Failed")
        self.assertIn("develop: Merge gate run 7 failure", component["message"])

    def test_branch_ci_skips_cancelled_pr_scoped_and_retired_runs(self) -> None:
        component, _ = self.branch_ci({"develop": [
            self.wf_run(9, 11, "cancelled"),
            self.wf_run(10, 11, "failure", event="pull_request_target"),
            self.wf_run(11, 99, "failure"),
            self.wf_run(12, 12, None, status="in_progress"),
            self.wf_run(8, 11, "failure"),
        ]})
        self.assertEqual(component["status"], "Failed")
        self.assertIn("develop: Pull Request run 8 failure", component["message"])
        self.assertNotIn("run 11 ", component["message"])

    def test_branch_ci_without_runs_is_ready(self) -> None:
        # No red run means nothing to fix; the message shows that no run was observed.
        component, _ = self.branch_ci({})
        self.assertEqual(component["status"], "Ready")
        self.assertIn("develop, daily, weekly, stable (0 workflow run(s))", component["message"])

    def test_branch_ci_unknown_when_runs_cannot_be_read(self) -> None:
        def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if "/runs?branch=" in endpoint:
                return False, None, "HTTP 502"
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh)
        component = next(c for c in report["status"]["components"] if c["name"] == "branch-ci")
        self.assertEqual((component["status"], component["reason"]), ("Unknown", "GitHubAPIError"))

    def test_audit_freshness_distinguishes_deferred_stale_failed_disabled_unknown(self) -> None:
        now = datetime(2026, 12, 10, 21, 0, tzinfo=timezone.utc)

        def snapshot(status: str, end: str) -> tuple[bool, Any, str]:
            raw = (json.dumps({"run_id": "1", "status": status, "end": end}) + "\n").encode()
            return True, {"encoding": "base64", "content": base64.b64encode(raw).decode("ascii")}, ""

        cases = [
            ("deferred", "2026-12-10T20:00:00+00:00", "success", None, ("Degraded", "Deferred")),
            ("completed", "2026-12-09T10:00:00+00:00", "success", None, ("Degraded", "Stale")),
            ("completed", "2026-12-10T20:00:00+00:00", "failure", 9300, ("Failing", "Failed")),
            ("completed", "2026-12-10T20:00:00+00:00", "success", None, ("Ready", "Healthy")),
        ]
        for disposition, end, run_conclusion, run_id, expected in cases:
            with self.subTest(disposition=disposition, run=run_conclusion, expected=expected):

                def gh(root: Path, endpoint: str, disp=disposition, stamp=end, conc=run_conclusion, rid=run_id) -> tuple[bool, Any, str]:
                    if "contents/audits/history.jsonl" in endpoint:
                        return snapshot(disp, stamp)
                    if "agent-ops.yml/runs" in endpoint:
                        return True, {"workflow_runs": [{
                            "id": rid or 9100, "conclusion": conc, "status": "completed",
                            "display_title": "Agent Ops: audit",
                        }]}, ""
                    return _healthy_gh_api(root, endpoint)

                report = ss.observe_agent_system(
                    ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh, now=now,
                )
                component = next(c for c in report["status"]["components"] if c["name"] == "audit")
                self.assertEqual((component["status"], component["reason"]), expected)

        def disabled_gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if "/actions/workflows?" in endpoint:
                return True, {"workflows": [
                    {"id": 2, "state": "disabled_manually", "path": ".github/workflows/agent-ops.yml"},
                ]}, ""
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=disabled_gh, now=now)
        component = next(c for c in report["status"]["components"] if c["name"] == "audit")
        self.assertEqual((component["status"], component["reason"]), ("Suspended", "Disabled"))

        def unknown_gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if "contents/audits/history.jsonl" in endpoint:
                return True, {"encoding": "base64", "content": ""}, ""
            if "agent-ops.yml/runs" in endpoint:
                return True, {"workflow_runs": []}, ""
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=unknown_gh, now=now)
        component = next(c for c in report["status"]["components"] if c["name"] == "audit")
        self.assertEqual((component["status"], component["reason"]), ("Unknown", "Unknown"))

    def test_fork_disables_scheduled_audit_and_fault_intake(self) -> None:
        def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if endpoint == "repos/{owner}/{repo}":
                return True, {"full_name": "someone/foodsavr", "default_branch": "develop", "fork": True}, ""
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh)
        by_name = {c["name"]: c for c in report["status"]["components"]}
        self.assertEqual((by_name["audit"]["status"], by_name["audit"]["reason"]), ("Suspended", "ForkDisabled"))
        self.assertEqual((by_name["fault-intake"]["status"], by_name["fault-intake"]["reason"]),
                         ("Suspended", "ForkDisabled"))
        self.assertEqual((by_name["feedback-intake"]["status"], by_name["feedback-intake"]["reason"]),
                         ("Suspended", "ForkDisabled"))
        self.assertEqual(by_name["agentctl"]["status"], "Ready")

    def test_fault_intake_reports_auth_failure_from_the_scheduled_poll(self) -> None:
        def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if "ops-maintenance.yml/runs" in endpoint:
                return True, {"workflow_runs": [
                    {"id": 46803156252, "conclusion": "failure", "status": "completed",
                     "display_title": "Ops & Maintenance: fault-intake"},
                    {"id": 9001, "conclusion": "success", "status": "completed",
                     "display_title": "Ops & Maintenance: web-monitor"},
                ]}, ""
            if "/actions/runs/46803156252/jobs" in endpoint:
                return True, {"jobs": [
                    {"name": "Authenticate to Google Cloud for telemetry polling (WIF)", "conclusion": "failure"},
                    {"name": "Run Fault Intake pipeline", "conclusion": "skipped"},
                ]}, ""
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh)
        component = next(c for c in report["status"]["components"] if c["name"] == "fault-intake")
        self.assertEqual((component["status"], component["reason"]), ("Failing", "AuthFailed"))
        self.assertIn("46803156252", component["message"])

    def test_feedback_intake_disabled_by_default_and_failing_run(self) -> None:
        # Default off: FEEDBACK_INTAKE_ENABLED unset -> Suspended, never Failing (#934).
        def disabled_gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if endpoint.startswith("repos/{owner}/{repo}/actions/variables"):
                return True, {"variables": [
                    {"name": "AUTO_HEAL_ENABLED", "value": "true"},
                    {"name": "TELEMETRY_POLL_ENABLED", "value": "true"},
                    {"name": "GCP_WORKLOAD_IDENTITY_PROVIDER_TEST", "value": "projects/1/locations/global/workloadIdentityPools/gh"},
                    {"name": "GCP_TELEMETRY_SERVICE_ACCOUNT_TEST", "value": "telemetry@proj-test.iam.gserviceaccount.com"},
                ]}, ""
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=disabled_gh)
        component = next(c for c in report["status"]["components"] if c["name"] == "feedback-intake")
        self.assertEqual((component["status"], component["reason"]), ("Suspended", "FeedbackIntakeDisabled"))
        self.assertIn("FEEDBACK_INTAKE_ENABLED", component["message"])
        self.assertIn("AUTO_FEEDBACK_PR_ENABLED", component["message"])

        # Enabled, but the latest scheduled run failed -> Failing/IntakeFailed.
        def failing_gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if "ops-maintenance.yml/runs" in endpoint:
                return True, {"workflow_runs": [
                    {"id": 9301, "conclusion": "failure", "status": "completed",
                     "display_title": "Ops & Maintenance: feedback-intake"},
                ]}, ""
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=failing_gh)
        component = next(c for c in report["status"]["components"] if c["name"] == "feedback-intake")
        self.assertEqual((component["status"], component["reason"]), ("Failing", "IntakeFailed"))
        self.assertIn("9301", component["message"])

        # Enabled, no run yet -> Unknown/NoIntakeRun.
        def norun_gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if "ops-maintenance.yml/runs" in endpoint:
                return True, {"workflow_runs": [
                    {"id": 9200, "conclusion": "success", "status": "completed",
                     "display_title": "Ops & Maintenance: fault-intake"},
                ]}, ""
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=norun_gh)
        component = next(c for c in report["status"]["components"] if c["name"] == "feedback-intake")
        self.assertEqual((component["status"], component["reason"]), ("Unknown", "NoIntakeRun"))

    def test_promote_reports_daily_validation_failure_when_promotion_succeeded(self) -> None:
        workflows = [
            {"id": 11, "name": "Pull Request", "state": "active", "path": ".github/workflows/pull-request.yml"},
            {"id": 12, "name": "Release", "state": "active", "path": ".github/workflows/release.yml"},
        ]

        def gh(root: Path, endpoint: str) -> tuple[bool, Any, str]:
            if "/actions/workflows?" in endpoint:
                return True, {"workflows": workflows}, ""
            if "/runs?branch=" in endpoint:
                workflow_id = int(endpoint.split("/actions/workflows/", 1)[1].split("/", 1)[0])
                branch = endpoint.split("branch=", 1)[1].split("&", 1)[0]
                if branch == "daily" and workflow_id == 11:
                    return True, {"workflow_runs": [
                        {"id": 47028304206, "workflow_id": 11, "status": "completed", "conclusion": "failure",
                         "event": "push"},
                    ]}, ""
                return True, {"workflow_runs": [
                    {"id": 1, "workflow_id": workflow_id, "status": "completed", "conclusion": "success",
                     "event": "push"},
                ]}, ""
            return _healthy_gh_api(root, endpoint)

        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh)
        component = next(c for c in report["status"]["components"] if c["name"] == "promote-channels")
        self.assertEqual((component["status"], component["reason"]), ("Failed", "DailyValidationFailed"))
        self.assertIn("47028304206", component["message"])
        self.assertIn("promotion ended with success", component["message"])

    def test_promote_reports_repair_in_progress_when_repair_pr_open(self) -> None:
        workflows = [
            {"id": 11, "name": "Pull Request", "state": "active", "path": ".github/workflows/pull-request.yml"},
            {"id": 12, "name": "Release", "state": "active", "path": ".github/workflows/release.yml"},
        ]
        fp = "sha256:" + ("a" * 64)
        alert_issue = {
            "number": 585,
            "title": "bug(ci): daily CI regression",
            "body": f"<!-- daily-ci-failure -->\n<!-- healing-fingerprint:{fp} -->\n",
        }
        repair_pr = {
            "number": 888,
            "html_url": "https://github.com/JoachimTislov/foodsavr/pull/888",
            "head": {"ref": "agent/issue-585"},
            "body": "Closes: #585",
        }

        for fail_promote in (True, False):
            def gh(root: Path, endpoint: str, _fail_promote: bool = fail_promote) -> tuple[bool, Any, str]:
                if "/actions/workflows?" in endpoint:
                    return True, {"workflows": workflows}, ""
                if "/issues?state=open&labels=area/ci" in endpoint:
                    return True, [alert_issue], ""
                if "/pulls?state=open" in endpoint:
                    return True, [repair_pr], ""
                if _fail_promote and "release.yml/runs" in endpoint:
                    return True, {"workflow_runs": [
                        {"id": 999, "display_title": "Release: promote", "status": "completed", "conclusion": "failure"},
                    ]}, ""
                if not _fail_promote and "/runs?branch=" in endpoint:
                    workflow_id = int(endpoint.split("/actions/workflows/", 1)[1].split("/", 1)[0])
                    branch = endpoint.split("branch=", 1)[1].split("&", 1)[0]
                    if branch == "daily" and workflow_id == 11:
                        return True, {"workflow_runs": [
                            {"id": 47028304206, "workflow_id": 11, "status": "completed", "conclusion": "failure",
                             "event": "push"},
                        ]}, ""
                    return True, {"workflow_runs": [
                        {"id": 1, "workflow_id": workflow_id, "status": "completed", "conclusion": "success",
                         "event": "push"},
                    ]}, ""
                return _healthy_gh_api(root, endpoint)

            report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), gh_api=gh)
            component = next(c for c in report["status"]["components"] if c["name"] == "promote-channels")
            self.assertEqual((component["status"], component["reason"]), ("Degraded", "RepairInProgress"))
            self.assertEqual(component["owner"], "agent")
            self.assertIn("https://github.com/JoachimTislov/foodsavr/pull/888", component["message"])

    def test_shell_hooks_degrade_local_agentctl(self) -> None:
        local = _healthy_local()
        local.shell_hooks = {
            "ok": False,
            "findings": [{"kind": "chpwd", "source": "/home/x/.zshrc", "detail": "eza"}],
            "fix": "Run every command with an absolute path and `< /dev/null`.",
        }
        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), local, offline=True)
        component = next(c for c in report["status"]["components"] if c["name"] == "agentctl")
        self.assertEqual(component["reason"], "LocalIntegrityFailed")
        self.assertIn("chpwd", component["message"])
        self.assertIn("< /dev/null", component["remediation"] or component["message"])

    def test_summary_adds_one_telemetry_line_only_when_present(self) -> None:
        report = ss.observe_agent_system(ROOT, _load_repo_manifest(), _healthy_local(), offline=True)
        self.assertNotIn("Telemetry", ss.render_summary(report))
        report["status"]["telemetry_24h"] = {
            "runs": 12, "exhausted_5h": 2, "exhausted_weekly": 0, "quota_wait_ms": 125000,
            "top_operation": {"operation": "ci_validation", "duration_ms": 600000, "share": 0.4123},
        }
        lines = [line for line in ss.render_summary(report).splitlines() if "Telemetry" in line]
        self.assertEqual(lines, ["Telemetry (24h): 12 runs, 2 5h-limit hits, 0 weekly-limit hits, "
                                 "125s quota wait, most time in ci_validation (41%)."])
        report["status"]["telemetry_24h"].update(top_operation=None, quota_wait_ms=0)
        self.assertIn("Telemetry (24h): 12 runs, 2 5h-limit hits, 0 weekly-limit hits.", ss.render_summary(report))

    def test_cli_offline_status_json_and_strict(self) -> None:
        proc = subprocess.run(
            [str(CLI), "status", "--offline", "-o", "json"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=True,
        )
        payload = json.loads(proc.stdout)
        self.assertEqual(payload["apiVersion"], ss.API_VERSION)
        self.assertEqual(payload["kind"], ss.KIND)
        self.assertTrue(payload["status"]["offline"])
        self.assertEqual(len(payload["status"]["components"]), 15)

        strict_bad = copy.deepcopy(_load_repo_manifest())
        strict_bad["spec"]["router"]["mode"] = "remote"
        with tempfile.TemporaryDirectory() as tmpdir:
            bad_manifest = Path(tmpdir) / "system.json"
            bad_manifest.write_text(json.dumps(strict_bad), encoding="utf-8")
            proc_strict = subprocess.run(
                [str(CLI), "status", "--offline", "--strict", "--manifest", str(bad_manifest)],
                cwd=ROOT,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc_strict.returncode, 1)
            self.assertIn("decision-router — degraded.", proc_strict.stdout)
            self.assertNotIn("\nReconcile:", proc_strict.stdout)


class TestVibeTrust(unittest.TestCase):
    def _home(self, tmpdir: str, toml: str | None) -> Path:
        home = Path(tmpdir)
        if toml is not None:
            (home / ".vibe").mkdir(parents=True, exist_ok=True)
            (home / ".vibe/trusted_folders.toml").write_text(toml, encoding="utf-8")
        return home

    def test_none_when_vibe_not_installed(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            home = self._home(tmpdir, None)
            with unittest.mock.patch("shutil.which", return_value=None):
                self.assertIsNone(ss.vibe_trust_status(ROOT, home=home))

    def test_trusted_exact_and_parent_folder(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir) / "wt" / "checkout"
            root.mkdir(parents=True)
            home = self._home(tmpdir, 'trusted = ["%s"]\nuntrusted = []\n' % (Path(tmpdir) / "wt").as_posix())
            trust = ss.vibe_trust_status(root, home=home)
            self.assertTrue(trust["installed"])
            self.assertTrue(trust["trusted"])

    def test_untrusted_worktree_and_untrusted_list(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir) / "wt"
            root.mkdir()
            home = self._home(tmpdir, 'trusted = ["/elsewhere"]\nuntrusted = []\n')
            trust = ss.vibe_trust_status(root, home=home)
            self.assertFalse(trust["trusted"])
            self.assertNotIn("error", trust)
            home2 = self._home(tmpdir, 'trusted = ["%s"]\nuntrusted = ["%s"]\n' % (tmpdir, root.as_posix()))
            self.assertFalse(ss.vibe_trust_status(root, home=home2)["trusted"])

    def test_missing_or_broken_toml_reports_error_not_trusted(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            home = Path(tmpdir)
            (home / ".vibe").mkdir(parents=True)  # Vibe installed, but no trusted_folders.toml
            trust = ss.vibe_trust_status(ROOT, home=home)
            self.assertFalse(trust["trusted"])
            self.assertIn("not found", trust["error"])
            (home / ".vibe/trusted_folders.toml").write_text("trusted = [unclosed\n", encoding="utf-8")
            trust = ss.vibe_trust_status(ROOT, home=home)
            self.assertFalse(trust["trusted"])
            self.assertIn("cannot parse", trust["error"])

    def test_component_warns_only_when_vibe_installed_and_untrusted(self) -> None:
        manifest = _load_repo_manifest()
        local = _healthy_local()
        report = ss.observe_agent_system(ROOT, manifest, local, offline=True)
        by_name = {c["name"]: c for c in report["status"]["components"]}
        self.assertEqual(by_name["vibe-trust"]["status"], "Ready")
        self.assertEqual(by_name["vibe-trust"]["reason"], "VibeNotInstalled")

        local = _healthy_local()
        local.vibe_trust = {"installed": True, "trusted_folders_file": "/home/x/.vibe/trusted_folders.toml", "trusted": True}
        report = ss.observe_agent_system(ROOT, manifest, local, offline=True)
        by_name = {c["name"]: c for c in report["status"]["components"]}
        self.assertEqual(by_name["vibe-trust"]["reason"], "TrustedFolder")

        local = _healthy_local()
        local.vibe_trust = {"installed": True, "trusted_folders_file": "/home/x/.vibe/trusted_folders.toml", "trusted": False}
        report = ss.observe_agent_system(ROOT, manifest, local, offline=True)
        component = next(c for c in report["status"]["components"] if c["name"] == "vibe-trust")
        self.assertEqual(component["status"], "Degraded")
        self.assertEqual(component["reason"], "UntrustedFolder")
        self.assertEqual(component["owner"], "owner")
        self.assertIn("#931", component["message"])
        self.assertIn("never edit that file", component["remediation"])
        self.assertEqual(report["status"]["phase"], "Degraded")
        self.assertIn("control-plane/vibe-trust", report["status"]["reconcile"]["owner"][0]["component"])


class TestGhProbe(unittest.TestCase):
    def test_personal_token_403_is_the_secrets_retry_signal(self) -> None:
        self.assertTrue(ss._harness_token_cannot_list(
            "gh: Resource not accessible by personal access token (HTTP 403)"))
        self.assertFalse(ss._harness_token_cannot_list("invalid json: Expecting value"))
        self.assertFalse(ss._harness_token_cannot_list("HTTP 403"))


if __name__ == "__main__":
    unittest.main()
