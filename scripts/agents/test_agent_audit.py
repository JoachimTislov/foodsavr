"""Nightly audit behavior through collection, comparison, and publishing."""

from datetime import datetime, timezone
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import agent_audit as audit


METRIC = "ci.validation.failure-rate"


def finding(metric=METRIC, title="Validation failures"):
    return {"metric_id": metric, "title": title, "evidence": f"{metric} rose",
            "recommendation": "Fix the failing step", "acceptance": "Validation passes"}


def snapshot(metrics, previous=None):
    deltas, statuses = audit.compare(metrics, previous)
    return {"status": "completed", "run_id": "123", "baseline": previous is None,
            "start": "2026-11-24T00:00:00+00:00", "end": "2026-11-25T00:00:00+00:00",
            "metrics": metrics, "deltas": deltas, "statuses": statuses,
            "prior_findings": previous["findings"] if previous else [],
            "previous_run_id": previous["run_id"] if previous else None}


class AuditTests(unittest.TestCase):
    def test_tuning_compares_arms_and_names_best_only_when_settled(self):
        knob = {"name": "depth", "variable": "DEPTH", "arms": [1, 3], "period_days": 1,
                "min_samples": 2, "objective": "queue-hours-ready-v2"}

        def pr(number, merged_at, ready_at):
            return {"number": number, "merged_at": merged_at, "timeline": [
                {"event": "ready_for_review", "created_at": ready_at}]}

        merged = [pr(1, "2026-12-01T10:00:00Z", "2026-12-01T08:00:00Z"),
                  pr(2, "2026-12-01T11:00:00Z", "2026-12-01T10:00:00Z"),
                  {"number": 3, "merged_at": "2026-12-01T12:00:00Z", "timeline": []}]
        day_arm = audit.tuning.arm(knob, audit.time("2026-12-01T10:00:00Z"))
        samples = audit.tuning_samples({"merged": merged}, {"depth": knob}, environ={})
        self.assertEqual([row["queue-hours-ready-v2"] for row in samples["depth"]], [2.0, 1.0])
        self.assertEqual({row["value"] for row in samples["depth"]}, {day_arm})
        one_arm = audit.tuning_metrics([{"tuning": samples}], {"depth": knob})
        self.assertIsNone(one_arm["tuning.depth.best"])
        other = 3 if day_arm == 1 else 1
        slower = {"depth": [{"pr": 9, "value": other, "queue-hours-ready-v2": 5.0},
                            {"pr": 10, "value": other, "queue-hours-ready-v2": 6.0}]}
        legacy = {"tuning": {"depth": [{"pr": 8, "value": other, "queue-hours": 0.1}]}}
        settled = audit.tuning_metrics([legacy, {"tuning": samples}, {"tuning": slower}], {"depth": knob})
        self.assertEqual(settled["tuning.depth.best"], day_arm)
        self.assertEqual(settled[f"tuning.depth.{other}.samples"], 2)
        pinned = audit.tuning_samples({"merged": merged[:1]}, {"depth": knob}, environ={"DEPTH": "4"})
        self.assertEqual(pinned["depth"][0] | {}, {"pr": 1, "value": 4, "mode": "pinned", "queue-hours-ready-v2": 2.0})
        bounded = knob | {"min": 0, "max": 3}
        for raw, value in (("9", 3), ("bogus", 0), ("0", 0)):
            row = audit.tuning_samples({"merged": merged[:1]}, {"depth": bounded}, environ={"DEPTH": raw})
            self.assertEqual(row["depth"][0]["value"], value)
        # A PR opened ready for review queues from its creation (#625).
        opened_ready = {"number": 5, "created_at": "2026-12-01T09:00:00Z",
                        "merged_at": "2026-12-01T12:00:00Z", "timeline": []}
        self.assertEqual(audit.queue_hours(opened_ready), 3.0)
        # Converting to draft is the hold: the PR is out of the queue until marked ready again.
        held = pr(4, "2026-12-01T12:00:00Z", "2026-12-01T08:00:00Z")
        held["timeline"].append({"event": "convert_to_draft", "created_at": "2026-12-01T09:00:00Z"})
        self.assertIsNone(audit.queue_hours(held))
        held["timeline"].append({"event": "ready_for_review", "created_at": "2026-12-01T11:00:00Z"})
        self.assertEqual(audit.queue_hours(held), 1.0)

    def test_converted_to_draft_counts_prs_held_in_the_window(self):
        start = audit.time("2026-12-01T00:00:00Z")
        end = audit.time("2026-12-02T00:00:00Z")
        prs = [
            {"number": 1, "timeline": [{"event": "convert_to_draft", "created_at": "2026-12-01T09:00:00Z"},
                                       {"event": "convert_to_draft", "created_at": "2026-12-01T10:00:00Z"}]},
            {"number": 2, "timeline": [{"event": "convert_to_draft", "created_at": "2026-11-30T09:00:00Z"}]},
            {"number": 3, "timeline": [{"event": "ready_for_review", "created_at": "2026-12-01T09:00:00Z"}]},
        ]
        self.assertEqual(audit.converted_to_draft(prs, start, end), 1)

    def test_collect_sources_keeps_closed_unmerged_prs_separate(self):
        start = audit.time("2026-12-01T00:00:00Z")
        end = audit.time("2026-12-02T00:00:00Z")
        closed = [
            {"number": 1, "merged_at": "2026-12-01T12:00:00Z", "updated_at": "2026-12-01T12:00:00Z"},
            {"number": 2, "merged_at": None, "updated_at": "2026-12-01T13:00:00Z"},
            {"number": 3, "merged_at": None, "updated_at": "2026-11-30T13:00:00Z"},
        ]
        with (patch.object(audit, "rows", return_value=[]),
              patch.object(audit, "pages", return_value=[]),
              patch.object(audit, "delivery_commits", return_value=[]),
              patch.object(audit, "api_path", return_value="pulls"),
              patch.object(audit, "gh_api", side_effect=[closed, []])):
            data = audit.collect_sources("owner/repo", start, end)
        self.assertEqual([pr["number"] for pr in data["merged"]], [1])
        self.assertEqual([pr["number"] for pr in data["closed_unmerged"]], [2])
        self.assertEqual(data["open"], [])

    def test_thresholds_are_alternatives_and_force_bypasses_them(self):
        self.assertFalse(audit.threshold_met(9, 4))
        self.assertTrue(audit.threshold_met(10, 0))
        self.assertTrue(audit.threshold_met(0, 5))
        self.assertTrue(audit.threshold_met(0, 0, force=True))
        self.assertFalse(audit.threshold_met(10, 5, minimum_sessions=11, minimum_merged=6))
        complete = {"status": "completed", "end": "2026-11-20"}
        self.assertEqual(audit.previous_audit([complete, {"status": "deferred"}]), complete)

    def test_metrics_from_fixture(self):
        start = datetime(2026, 11, 24, tzinfo=timezone.utc)
        end = datetime(2026, 11, 25, tzinfo=timezone.utc)
        first = "2026-11-24T01:00:00Z"
        last = "2026-11-24T03:00:00Z"
        data = {
            "merged": [{"number": 42, "created_at": first, "merged_at": last,
                        "merge_bot": False, "rebases": 1, "sent_behind": 3, "timeline": [
                            {"event": "labeled", "label": {"name": "risk/security"}, "created_at": first},
                            {"event": "head_ref_force_pushed", "created_at": last},
                            {"event": "reviewed", "submitted_at": last, "commit_id": "abc"},
                        ]}],
            "open": [], "held": 2,
            "reviews": [{"pr": 42, "head_sha": "abc", "provider": "codex",
                         "status": "approved", "summary": "Review", "diff_truncated": True}],
            "runs": [{"name": "Validation", "conclusion": "failure", "run_attempt": 2,
                      "run_started_at": first, "updated_at": last, "maven_429": True},
                     {"name": "Agent Ops: review #42", "display_title": "Agent Ops: review #42",
                      "path": ".github/workflows/agent-ops.yml@develop",
                      "conclusion": "cancelled", "run_attempt": 1,
                      "event": "workflow_dispatch"},
                     # A checks-only Pull Request run (weekly agent check) contributes
                     # no duration; only the executed Validation-suite span counts.
                     {"name": "Pull Request", "conclusion": "success", "run_attempt": 1,
                      "run_started_at": first, "updated_at": "2026-11-24T04:00:00Z"},
                     {"name": "Pull Request", "conclusion": "success", "run_attempt": 1,
                      "run_started_at": "2026-11-24T05:00:00Z",
                      "updated_at": "2026-11-24T08:30:00Z", "validation_hours": 1.0}],
            "delivery_commits": ["feat: one\n\nAgent-Session: codex:a",
                                 "feat: two\n\nAgent-Session:\n  - codex: a",
                                 "fix: human\n\nAgent-Session: none (human)", "fix: missing"],
        }
        metrics = audit.compute_metrics(data, start, end)
        expected = {
            "pr.merged": 1, "pr.open": 0, "pr.merge-hours-p50": 2, "pr.merge-hours-p90": 2,
            "pr.42.owner-wait-hours": 2, "pr.42.rebases": 1, "pr.42.force-pushes": 1,
            "pr.42.review-rounds": 1, "pr.human-merge-share": 1,
            "process.merge-42.sent-behind": 3, "process.converted-to-draft": 2,
            "review.codex.approved-share": 1, "review.codex.hollow-share": 1,
            "review.redispatched": 1, "ci.maven-429": 1, METRIC: 1,
            "ci.agent-review.cancel-rate": 1, "ci.validation.rerun-rate": 1,
            "ci.validation.median-hours": 1.5, "agent.delivered-sessions": 1, "agent.delivered-harness.codex": 1,
            "agent.actions-runs": 1,
            "agent.commits-missing-trailer": 1,
        }
        self.assertEqual({key: metrics[key] for key in expected}, expected)

    def test_checks_only_runs_do_not_count_as_validation_durations(self):
        def job(name, conclusion, started=None, ended=None):
            return {"name": name, "conclusion": conclusion, "started_at": started, "completed_at": ended}

        checks_only = [  # Weekly agent check / operation=checks dispatch.
            job("Decide whether to run CI", "success", "2026-11-24T01:00:00Z", "2026-11-24T01:20:00Z"),
            job("Agent system validation", "success", "2026-11-24T01:20:00Z", "2026-11-24T01:25:00Z"),
            job("Detect changed areas", "skipped"),
            job("Web smoke test", "skipped"),
            job("Validation status (result)", "skipped"),
        ]
        self.assertIsNone(audit.validation_hours(checks_only))
        reuse_only = [job("Validation status (result)", "success", "2026-11-24T01:00:00Z", "2026-11-24T01:01:00Z")]
        self.assertIsNone(audit.validation_hours(reuse_only))
        validating = [
            job("Detect changed areas", "success", "2026-11-24T01:00:00Z", "2026-11-24T01:05:00Z"),
            job("Web smoke test", "success", "2026-11-24T01:05:00Z", "2026-11-24T01:35:00Z"),
            job("Validation status (result)", "success", "2026-11-24T01:35:00Z", "2026-11-24T01:36:00Z"),
        ]
        self.assertEqual(audit.validation_hours(validating), 0.6)
        for name in ("Web validation / Web smoke test", "Web validation / Web full E2E"):
            validating[1] = job(name, "success", "2026-11-24T01:05:00Z", "2026-11-24T01:35:00Z")
            self.assertEqual(audit.validation_hours(validating), 0.6)

    def test_baseline_then_all_recommendation_statuses(self):
        metrics = {METRIC: .7, "ci.maven-429": 3, "pr.42.rebases": 1, "pr.42.force-pushes": 1}
        first = snapshot(metrics)
        audit.apply_model(first, {"status": "succeeded"}, {"findings": [finding(m) for m in metrics]})
        self.assertIn("Baseline", audit.report(first))
        self.assertEqual(first["deltas"], {})
        second = snapshot({METRIC: .4, "ci.maven-429": 0, "pr.42.rebases": 1, "pr.42.force-pushes": 2}, first)
        self.assertEqual(second["deltas"], {METRIC: -.3, "ci.maven-429": -3,
                                            "pr.42.rebases": 0, "pr.42.force-pushes": 1})
        self.assertEqual(list(second["statuses"].values()), ["improving", "resolved", "unchanged", "regressed"])
        third = snapshot({METRIC: .4}, first)
        self.assertEqual(list(third["statuses"].values())[1:], ["not-observed"] * 3)

    def test_fingerprint_ignores_prose_and_filters_uncited_findings(self):
        metrics = {METRIC: .9}
        first = audit.findings_from_model({"findings": [finding(), finding(title="Renamed")]}, metrics)
        second = audit.findings_from_model({"findings": [
            finding("missing.metric"), finding() | {"evidence": "No citation"}, finding(title="Renamed")]}, metrics)
        self.assertEqual(len(first), 1)
        self.assertEqual(len(second), 1)
        self.assertEqual(first[0]["id"], second[0]["id"])

    def test_report_escapes_model_markup(self):
        result = snapshot({METRIC: .9})
        audit.apply_model(result, {"status": "succeeded"},
                          {"findings": [finding(title="<script>|[@owner](url)")]})
        markdown = audit.report(result)
        self.assertIn("&lt;script&gt;\\|\\[&#64;owner\\]\\(url\\)", markdown)
        self.assertNotIn("<script>", markdown)

    def test_unavailable_model_publishes_metrics_only(self):
        first = snapshot({METRIC: .9})
        audit.apply_model(first, {"status": "succeeded"}, {"findings": [finding()]})
        result = snapshot({METRIC: .8}, first)
        reset = "2026-11-26T00:00:00Z"
        audit.apply_model(result, {"status": "unavailable", "resets_at": reset}, {"findings": [finding()]})
        self.assertEqual(audit.repeated_findings(result), [])
        markdown = audit.report(result)
        self.assertIn(f"| `{METRIC}` | 0.8 | -0.1 |", markdown)
        self.assertIn(reset, markdown)
        self.assertNotIn("Fix the failing step", markdown)

    def test_stale_artifact_cannot_rewind_history(self):
        old = snapshot({METRIC: .9})
        newer = old | {"run_id": "124", "end": "2026-11-26T00:00:00+00:00"}
        self.assertFalse(audit.current_snapshot(old, [newer]))

    @patch.dict("os.environ", {"GITHUB_REPOSITORY": "example/repo"})
    def test_repeated_finding_creates_then_updates_one_issue(self):
        first = snapshot({METRIC: .9})
        payload = {"findings": [finding()]}
        audit.apply_model(first, {"status": "succeeded"}, payload)
        self.assertEqual(audit.repeated_findings(first), [])
        result = snapshot({METRIC: .9}, first)
        audit.apply_model(result, {"status": "succeeded"}, payload)
        tracking = {"number": 2, "node_id": "track", "user": {"login": audit.BOT},
                    "body": "<!-- agent-audit:tracking -->\nNightly results"}
        issues = [tracking]
        writes = []

        def github(endpoint, *, method, data):
            writes.append((endpoint, method, data))
            if endpoint == "graphql":
                return {"data": {"repository": {"pinnedIssues": {"nodes": [{"issue": {"id": "track"}}]}}}}
            if endpoint == "repos/example/repo/issues" and method == "POST":
                issues.append({"number": 3, "user": {"login": audit.BOT}, **data})
            return None

        with patch.object(audit, "pages", side_effect=lambda repo, suffix, **kwargs: issues if suffix == "issues" else []):
            with patch.object(audit, "gh_api", side_effect=github), patch.object(audit, "fetch_history"), \
                    patch.object(audit, "rows", return_value=[first | {"run_id": "122", "end": first["start"]}]):
                result["previous_run_id"] = "122"
                audit.publish(result)
                audit.publish(result)
        self.assertEqual(len(issues), 2)
        self.assertEqual(sum(endpoint.endswith("/issues/3") and method == "PATCH"
                             for endpoint, method, data in writes), 1)


    @patch.dict("os.environ", {"GITHUB_REPOSITORY": "example/repo"})
    def test_deferred_snapshot_publishes_a_deferred_comment_only(self):
        deferred = {"run_id": "200", "start": "2026-11-24T00:00:00+00:00",
                    "end": "2026-11-25T00:00:00+00:00", "sessions": 3, "merged": 1,
                    "status": "deferred", "previous_run_id": None}
        tracking = {"number": 2, "node_id": "track", "user": {"login": audit.BOT},
                    "body": "<!-- agent-audit:tracking -->\nNightly results"}
        writes = []

        def github(endpoint, *, method, data):
            writes.append((endpoint, method, data))
            if endpoint == "graphql":
                return {"data": {"repository": {"pinnedIssues": {"nodes": [{"issue": {"id": "track"}}]}}}}
            return None

        with patch.object(audit, "pages", side_effect=lambda repo, suffix, **kwargs: [tracking] if suffix == "issues" else []), \
                patch.object(audit, "gh_api", side_effect=github), patch.object(audit, "fetch_history"), \
                patch.object(audit, "rows", return_value=[]):
            audit.publish(deferred)
        posts = [(endpoint, data) for endpoint, method, data in writes if method == "POST" and endpoint != "graphql"]
        self.assertEqual([endpoint for endpoint, _ in posts], ["repos/example/repo/issues/2/comments"])
        self.assertIn("Audit deferred", posts[0][1]["body"])

    def test_unresolvable_head_makes_sent_behind_unknown(self):
        merge = {"number": 1, "merge_commit_sha": "tip", "commits": 1, "base": {"ref": "develop"},
                 "merged_at": "2026-11-24T02:00:00Z"}
        candidate = {"number": 2, "base": {"ref": "develop"}, "created_at": "2026-11-24T01:00:00Z",
                     "head": {"sha": "missing"}, "timeline": []}
        with patch.object(audit, "git", return_value="base\n"), \
                patch.object(audit, "is_ancestor", return_value=None):
            self.assertIsNone(audit.count_behind(merge, [merge, candidate]))
        with patch.object(audit, "git", return_value="base\n"), \
                patch.object(audit, "is_ancestor", side_effect=lambda ancestor, head: ancestor == "base"):
            self.assertEqual(audit.count_behind(merge, [merge, candidate]), 1)

    def test_malformed_router_output_keeps_the_deterministic_report(self):
        metrics = {METRIC: .9}
        workflow = json.loads((Path(__file__).resolve().parents[2] / audit.WORKFLOW).read_text())
        with tempfile.TemporaryDirectory() as directory:
            workflow_path = Path(directory) / "workflow.json"
            workflow_path.write_text(json.dumps(workflow))
            snapshot_path = Path(directory) / "audit.json"
            snapshot_path.write_text(json.dumps(snapshot(metrics) | {"findings": [], "model": {}}))
            crashed = subprocess.CompletedProcess([], 1, stdout="provider crashed\n", stderr="")
            with patch.object(audit, "WORKFLOW", workflow_path), \
                    patch.object(audit.shutil, "which", side_effect=lambda name: "/bin/true" if name == "codex" else None), \
                    patch.object(audit.subprocess, "run", return_value=crashed):
                audit.model(snapshot_path)
            saved = json.loads(snapshot_path.read_text())
            self.assertEqual(json.loads(workflow_path.read_text()), workflow)
        self.assertEqual(saved["model"]["status"], "unavailable")
        self.assertEqual(saved["metrics"], metrics)
        self.assertEqual(saved["findings"], [])
        self.assertEqual(audit.routed_result('{"status": "succeeded", "steps": []}')[0]["status"], "invalid-output")

    def test_job_log_allows_escape_sequences_and_falls_back_on_older_gh(self):
        calls = []

        def gh(args, **kwargs):
            calls.append(args)
            if "--allow-escape-sequences" in args:
                return subprocess.CompletedProcess(args, 1, "", "unknown flag: --allow-escape-sequences")
            return subprocess.CompletedProcess(args, 0, "\x1b[36mlog\x1b[0m", "")

        with patch.object(audit.subprocess, "run", side_effect=gh):
            self.assertEqual(audit.job_log("example/repo", 7), ("\x1b[36mlog\x1b[0m", False))
        self.assertEqual(calls[0][:3], ["gh", "api", "--allow-escape-sequences"])
        self.assertEqual(len(calls), 2)
        forbidden = subprocess.CompletedProcess([], 1, "", "HTTP 403: Resource not accessible")
        with patch.object(audit.subprocess, "run", return_value=forbidden):
            self.assertEqual(audit.job_log("example/repo", 7), ("", True))

    def test_github_api_retries_a_transient_failure(self):
        calls = []

        def gh(args, **kwargs):
            calls.append(args)
            if len(calls) == 1:
                return subprocess.CompletedProcess(args, 1, "", "connection reset by peer")
            return subprocess.CompletedProcess(args, 0, '{"ok": true}\n', "")

        with patch.object(audit.subprocess, "run", side_effect=gh), \
                patch.object(audit, "sleep") as sleep:
            self.assertEqual(audit.gh_api("repos/example/foodsavr"), {"ok": True})
        self.assertEqual(len(calls), 2)
        sleep.assert_called_once_with(1)

    def test_github_api_waits_out_a_secondary_rate_limit(self):
        def fail(stdout, stderr):
            return subprocess.CompletedProcess([], 1, stdout, stderr)

        limited = "gh: You have exceeded a secondary rate limit (HTTP 403)\n"
        # Captured from `gh api --include` (gh 2.105, color off): the status
        # line ends in LF and every header line, including the blank line, in CRLF.
        secondary = (
            "HTTP/2.0 403 Forbidden\n"
            "Access-Control-Expose-Headers: ETag, Link, Location, Retry-After, X-RateLimit-Reset\r\n"
            "X-RateLimit-Reset: 9999\r\n"
            "\r\n"
            "{}"
        )
        with patch.object(audit, "wall_clock", return_value=1_000), \
                patch.object(audit.subprocess, "run", return_value=fail(secondary, limited)), \
                patch.object(audit, "sleep") as sleep:
            with self.assertRaises(subprocess.CalledProcessError):
                audit.gh_api("repos/example/foodsavr/actions/runs/1/jobs")
        self.assertEqual(sleep.call_args_list[0].args, (60,))

        included = (
            "HTTP/2.0 403 Forbidden\n"
            "Access-Control-Expose-Headers: ETag, Link, Location, Retry-After, X-RateLimit-Reset\r\n"
            "Retry-After: 90\r\n"
            "\r\n"
            "{\"message\":\"secondary rate limit\"}"
        )
        with patch.object(audit.subprocess, "run", return_value=fail(included, limited)), \
                patch.object(audit, "sleep") as sleep:
            with self.assertRaises(subprocess.CalledProcessError):
                audit.gh_api("repos/example/foodsavr/actions/runs/1/jobs")
        self.assertEqual(sleep.call_args_list[0].args, (90,))

        reset = (
            "HTTP/2.0 403 Forbidden\n"
            "X-RateLimit-Reset: 1120\r\n"
            "\r\n"
            "{}"
        )
        with patch.object(audit, "wall_clock", return_value=1_000), \
                patch.object(audit.subprocess, "run",
                             return_value=fail(reset, "gh: API rate limit exceeded (HTTP 403)\n")), \
                patch.object(audit, "sleep") as sleep:
            with self.assertRaises(subprocess.CalledProcessError):
                audit.gh_api("repos/example/foodsavr/actions/runs/1/jobs")
        self.assertEqual(sleep.call_args_list[0].args, (120,))

    def test_included_pages_still_parse_as_json(self):
        # Color off (CI, and `NO_COLOR`): `[HTTP/…` and `,HTTP/…`, CRLF headers,
        # and the slurp `]` glued to the last page. Captured from gh 2.105
        # against api.github.com and from the reviewer's HTTP/1.0 stub.
        captured = [
            (
                "[HTTP/2.0 200 OK\n"
                "X-RateLimit-Remaining: 10\r\n"
                "\r\n"
                "{\"jobs\":[{\"id\":1}]}\n"
                ",HTTP/2.0 200 OK\n"
                "X-RateLimit-Remaining: 9\r\n"
                "\r\n"
                "{\"jobs\":[{\"id\":2}]}]"
            ),
            (
                "[HTTP/1.0 200 OK\r\n"
                "Server: x\r\n"
                "\r\n"
                "{\"jobs\":[{\"id\":1}]}\r\n"
                ",HTTP/1.0 200 OK\r\n"
                "Server: x\r\n"
                "\r\n"
                "{\"jobs\":[{\"id\":2}]}]"
            ),
            # Color on: the wrapper `[` and the comma sit on their own lines.
            (
                "[\n"
                "  HTTP/2.0 200 OK\n"
                "X-RateLimit-Remaining: 10\r\n"
                "\r\n"
                "{\"jobs\": [{\"id\": 1}]}\n"
                "  ,\n"
                "  HTTP/2.0 200 OK\n"
                "X-RateLimit-Remaining: 9\r\n"
                "\r\n"
                "{\"jobs\": [{\"id\": 2}]}\n"
                "]\n"
            ),
        ]
        seen = []

        def gh(args, **kwargs):
            seen.append(args)
            return subprocess.CompletedProcess(args, 0, captured[len(seen) - 1], "")

        for _stdout in captured:
            with patch.object(audit.subprocess, "run", side_effect=gh):
                self.assertEqual(
                    audit.gh_api("repos/example/foodsavr/actions/runs/1/jobs", pages=True),
                    [{"jobs": [{"id": 1}]}, {"jobs": [{"id": 2}]}],
                )
        self.assertIn("--include", seen[0])
        self.assertIn("--slurp", seen[0])
        single = "HTTP/2.0 200 OK\nServer: x\r\n\r\n{\"ok\":true}"
        with patch.object(audit.subprocess, "run",
                          return_value=subprocess.CompletedProcess([], 0, single, "")):
            self.assertEqual(audit.gh_api("repos/example/foodsavr"), {"ok": True})

    def test_github_api_does_not_retry_a_missing_resource(self):
        missing = subprocess.CompletedProcess([], 1, "", "HTTP 404: Not Found")
        with patch.object(audit.subprocess, "run", return_value=missing), \
                patch.object(audit, "sleep") as sleep:
            with self.assertRaises(subprocess.CalledProcessError):
                audit.gh_api("repos/example/foodsavr/actions/runs/1")
        sleep.assert_not_called()

    def test_github_api_does_not_retry_a_creating_post(self):
        calls = []

        def gh(args, **kwargs):
            calls.append(args)
            return subprocess.CompletedProcess(args, 1, "", "HTTP 502: Bad Gateway")

        with patch.object(audit.subprocess, "run", side_effect=gh), \
                patch.object(audit, "sleep") as sleep:
            with self.assertRaises(subprocess.CalledProcessError):
                audit.gh_api("repos/example/foodsavr/issues", method="POST", data={"title": "audit"})
        self.assertEqual(len(calls), 1)
        sleep.assert_not_called()
        calls.clear()
        with patch.object(audit.subprocess, "run", side_effect=gh), \
                patch.object(audit, "sleep") as sleep:
            with self.assertRaises(subprocess.CalledProcessError):
                audit.gh_api("repos/example/foodsavr/actions/runs/1/jobs")
        self.assertEqual(len(calls), 5)
        self.assertEqual(sleep.call_count, 4)

    def test_one_jobs_lookup_failure_leaves_the_run_unreadable(self):
        run = {"id": 46138170447, "name": "Pull Request",
               "path": ".github/workflows/pull-request.yml", "conclusion": "success"}
        with patch.object(audit, "pages", side_effect=subprocess.CalledProcessError(1, "gh")):
            self.assertEqual(audit.collect_run_evidence("example/foodsavr", run, audit.Event()), [])
        self.assertTrue(run["log_unavailable"])
        self.assertTrue(run["jobs_unavailable"])

    def test_a_total_jobs_outage_still_fails_the_window(self):
        self.assertTrue(audit.jobs_outage([{"jobs_unavailable": True}, {"jobs_unavailable": True}]))
        self.assertFalse(audit.jobs_outage([{"jobs_fetched": True}, {"jobs_unavailable": True}]))
        self.assertFalse(audit.jobs_outage([{"log_unavailable": True}]))


if __name__ == "__main__":
    unittest.main()
