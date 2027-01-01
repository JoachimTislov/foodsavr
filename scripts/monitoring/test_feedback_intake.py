#!/usr/bin/env python3
"""Unit tests for feedback_intake: corroboration, dedup, intent gate, circuit breakers, e2e fixture.

Synthetic secret/token fixtures are constructed dynamically (concatenation) so secret
scanners like GitGuardian never see a complete credential-shaped string in this file.
"""

import json
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from scripts.agents.redaction import Redactor  # noqa: E402
from scripts.monitoring.feedback_intake import (  # noqa: E402
    FEEDBACK_FINGERPRINT_MARKER_RE,
    cluster_submissions,
    classify_intent,
    count_feedback_attempts,
    extract_feedback_fingerprint,
    is_corroborated,
    process_submissions,
    render_issue_body,
    render_pr_body,
)
from scripts.monitoring.feedback_schema import make_feedback_submission, make_redactor  # noqa: E402
from scripts.monitoring.poll_feedback import FeedbackState, poll_new_submissions  # noqa: E402


def synthetic_token() -> str:
    return "gh" + "o_" + "Z9y8X7w6" * 4


SYNTHETIC_EMAIL = "someone@example.com"


class FakeGhClient:
    def __init__(
        self,
        issues: list[dict[str, Any]] | None = None,
        prs: list[dict[str, Any]] | None = None,
        comments: dict[int, list[dict[str, Any]]] | None = None,
    ) -> None:
        self.issues = issues or []
        self.prs = prs or []
        self.comments = comments or {}
        self.created: list[dict[str, Any]] = []
        self.added_comments: list[tuple[int, str]] = []
        self.label_edits: list[tuple[int, list[str], list[str]]] = []
        self.dispatched: list[tuple[int, str]] = []
        self._next = 900

    def ensure_label(self, name: str) -> None:
        return None

    def search_feedback_issues(self, fingerprint: str, *, state: str = "all") -> list[dict[str, Any]]:
        out = []
        for issue in self.issues:
            if extract_feedback_fingerprint(issue.get("body") or "") != fingerprint:
                continue
            issue_state = issue.get("state", "open")
            if state == "all" or issue_state == state:
                out.append(issue)
        return out

    def list_open_feedback_prs(self) -> list[dict[str, Any]]:
        return [p for p in self.prs if p.get("state", "open") == "open"]

    def get_issue_comments(self, number: int) -> list[dict[str, Any]]:
        return self.comments.get(number, [])

    def create_issue(self, title: str, body: str, labels: list[str]) -> dict[str, Any]:
        num = self._next
        self._next += 1
        issue = {
            "number": num, "title": title, "body": body, "state": "open",
            "labels": [{"name": l} for l in labels],
            "url": f"https://github.com/o/r/issues/{num}",
        }
        self.issues.append(issue)
        self.created.append(issue)
        return issue

    def comment_issue(self, number: int, body: str) -> None:
        self.added_comments.append((number, body))
        self.comments.setdefault(number, []).append({"body": body})

    def edit_issue_labels(self, number: int, *, add: list[str] | None = None, remove: list[str] | None = None) -> None:
        self.label_edits.append((number, add or [], remove or []))
        for issue in self.issues:
            if issue["number"] == number:
                names = {l["name"] for l in issue["labels"]}
                names.difference_update(remove or [])
                names.update(add or [])
                issue["labels"] = [{"name": n} for n in sorted(names)]

    def dispatch_implement(self, number: int, ref: str) -> None:
        self.dispatched.append((number, ref))


def bug_submission(sid: str, message: str = "Save button crashes the app", route: str = "/home") -> Any:
    return make_feedback_submission(submission_id=sid, message=message, category="bug", route=route)


class CorroborationTest(unittest.TestCase):
    def test_single_uncorroborated_submission_is_not_corroborated(self) -> None:
        cluster = cluster_submissions([bug_submission("s1")])[list(cluster_submissions([bug_submission("s1")]))[0]]
        ok, reason = is_corroborated(cluster, threshold=2)
        self.assertFalse(ok)
        self.assertIn("reach 1", reason)

    def test_reach_threshold_corroborates(self) -> None:
        subs = [bug_submission("s1"), bug_submission("s2", "Save button crashes the app.")]
        cluster = list(cluster_submissions(subs).values())[0]
        ok, reason = is_corroborated(cluster, threshold=2)
        self.assertTrue(ok)
        self.assertIn("reach 2", reason)

    def test_reproduction_and_telemetry_fault_corroborate(self) -> None:
        repro = make_feedback_submission(submission_id="r1", message="Crash on open", category="bug", route="/x", reproduced=True)
        cluster = list(cluster_submissions([repro]).values())[0]
        ok, _ = is_corroborated(cluster, threshold=5)
        self.assertTrue(ok)
        plain = list(cluster_submissions([bug_submission("t1")]).values())[0]
        ok, reason = is_corroborated(plain, threshold=5, telemetry_faults={plain.symptom})
        self.assertTrue(ok)
        self.assertIn("telemetry", reason)


class IntentGateTest(unittest.TestCase):
    def test_improvement_escalates_to_human(self) -> None:
        cluster = list(cluster_submissions([
            make_feedback_submission(submission_id="a", message="add dark mode", category="improvement", route="/settings"),
            make_feedback_submission(submission_id="b", message="add dark mode please", category="improvement", route="/settings"),
        ]).values())[0]
        intent, reason = classify_intent(cluster)
        self.assertEqual(intent, "human")

    def test_one_way_door_keywords_escalate_to_human(self) -> None:
        for message in ("change the Firestore schema for this", "security vulnerability in login", "please add export my data"):
            cluster = list(cluster_submissions([bug_submission("x", message)]).values())[0]
            intent, _ = classify_intent(cluster)
            self.assertEqual(intent, "human", message)

    def test_clear_bug_is_implement_eligible(self) -> None:
        cluster = list(cluster_submissions([bug_submission("x")]).values())[0]
        intent, _ = classify_intent(cluster)
        self.assertEqual(intent, "implement")


class ProcessSubmissionsTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.state = FeedbackState(Path(self.tmp.name) / "state.json")

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def run_pipeline(self, subs, gh, **kwargs):
        kwargs.setdefault("dispatch", True)
        return process_submissions(subs, gh, self.state, **kwargs)

    def test_uncorroborated_single_submission_never_dispatches(self) -> None:
        gh = FakeGhClient()
        summary = self.run_pipeline([bug_submission("s1")], gh)
        self.assertEqual(summary["results"][0]["outcome"], "triage")
        self.assertEqual(gh.dispatched, [])
        self.assertEqual(len(gh.created), 1)
        labels = {l["name"] for l in gh.created[0]["labels"]}
        self.assertIn("triage/needs-triage", labels)
        self.assertNotIn("triage/ready-for-agent", labels)

    def test_corroborated_bug_cluster_creates_one_issue_and_dispatches(self) -> None:
        gh = FakeGhClient()
        subs = [bug_submission("s1"), bug_submission("s2", "Save button crashes the app!")]
        summary = self.run_pipeline(subs, gh)
        outcomes = {r["submission_id"]: r["outcome"] for r in summary["results"]}
        self.assertEqual(outcomes, {"s1": "pr", "s2": "pr"})
        self.assertEqual(len(gh.created), 1)  # exactly one deduplicated issue
        self.assertEqual(len(gh.dispatched), 1)
        number, ref = gh.dispatched[0]
        self.assertEqual(number, gh.created[0]["number"])
        self.assertEqual(ref, "develop")
        # Attempt marker posted for the circuit breaker.
        self.assertTrue(any("<!-- feedback-attempt:1 -->" in body for _, body in gh.added_comments))

    def test_dry_run_does_not_mutate_and_does_not_persist(self) -> None:
        gh = FakeGhClient()
        subs = [bug_submission("s1"), bug_submission("s2")]
        summary = process_submissions(subs, gh, self.state, dry_run=True, dispatch=True)
        self.assertTrue(summary["dry_run"])
        self.assertEqual(gh.created, [])
        self.assertEqual(gh.dispatched, [])
        self.assertEqual(self.state.processed, {})

    def test_dedup_against_open_issue_comments_instead_of_creating(self) -> None:
        # First run creates the issue; a later run with the same cluster only comments.
        gh2 = FakeGhClient()
        subs = [bug_submission("s1"), bug_submission("s2")]
        process_submissions(subs, gh2, FeedbackState(Path(self.tmp.name) / "other.json"), dispatch=True)
        issue = gh2.created[0]
        gh3 = FakeGhClient(issues=[issue])
        state3 = FeedbackState(Path(self.tmp.name) / "third.json")
        summary = process_submissions([bug_submission("s3", "Save button crashes the app??")], gh3, state3, dispatch=True)
        self.assertEqual(len(gh3.created), 0)
        self.assertEqual(summary["results"][0]["outcome"], "duplicate")
        self.assertTrue(gh3.added_comments)

    def test_dedup_against_closed_issue(self) -> None:
        sub = bug_submission("s1")
        cluster = list(cluster_submissions([sub]).values())[0]
        body = render_issue_body(cluster, corroboration="reach 2 >= 2", intent="implement")
        closed = {"number": 42, "body": body, "state": "closed", "labels": [], "title": "t", "url": "u"}
        gh = FakeGhClient(issues=[closed])
        summary = process_submissions([bug_submission("s2"), bug_submission("s3")], gh, self.state, dispatch=True)
        self.assertEqual(gh.created, [])
        self.assertTrue(all(r["outcome"] == "duplicate" and "42" in (r["ref"] or "") for r in summary["results"]))

    def test_intent_gate_escalates_feature_request_without_pr(self) -> None:
        gh = FakeGhClient()
        subs = [
            make_feedback_submission(submission_id="f1", message="please add a shopping list export", category="improvement", route="/list"),
            make_feedback_submission(submission_id="f2", message="please add a shopping list export", category="improvement", route="/list"),
        ]
        summary = self.run_pipeline(subs, gh)
        self.assertEqual({r["outcome"] for r in summary["results"]}, {"triage"})
        self.assertEqual(gh.dispatched, [])
        labels = {l["name"] for l in gh.created[0]["labels"]}
        self.assertIn("triage/ready-for-human", labels)

    def test_circuit_breaker_max_open_prs_holds_for_human(self) -> None:
        prs = [{"number": i, "body": f"<!-- feedback-fingerprint:sha256:{'0'*64} -->", "state": "open"} for i in range(3)]
        gh = FakeGhClient(prs=prs)
        subs = [bug_submission("s1"), bug_submission("s2")]
        summary = self.run_pipeline(subs, gh, max_open_prs=3)
        self.assertEqual({r["outcome"] for r in summary["results"]}, {"triage"})
        self.assertEqual(gh.dispatched, [])
        labels = {l["name"] for l in gh.created[0]["labels"]}
        self.assertIn("triage/ready-for-human", labels)
        self.assertIn("Circuit Breaker", gh.created[0]["body"])

    def test_max_attempts_escalates_existing_issue_to_human(self) -> None:
        sub = bug_submission("s1")
        cluster = list(cluster_submissions([sub]).values())[0]
        body = render_issue_body(cluster, corroboration="reach 2 >= 2", intent="implement")
        issue = {"number": 77, "body": body, "state": "open", "labels": [{"name": "type/bug"}], "title": "t", "url": "u"}
        gh = FakeGhClient(issues=[issue], comments={77: [{"body": "<!-- feedback-attempt:1 -->"}]})
        summary = process_submissions([bug_submission("s2", "Save button crashes the app!!")], gh, self.state, dispatch=True, max_attempts=1)
        self.assertEqual(summary["results"][0]["outcome"], "triage")
        self.assertEqual(gh.dispatched, [])
        self.assertTrue(any(add == ["triage/ready-for-human"] for _, add, _ in gh.label_edits))

    def test_rerun_is_idempotent(self) -> None:
        gh = FakeGhClient()
        subs = [bug_submission("s1"), bug_submission("s2")]
        first = self.run_pipeline(subs, gh)
        self.assertEqual(first["processed"], 2)
        second = self.run_pipeline(subs, gh)
        self.assertEqual(second["processed"], 0)
        self.assertEqual(len(gh.created), 1)
        self.assertEqual(len(gh.dispatched), 1)
        self.assertIn("s1", self.state.processed)
        self.assertEqual(self.state.processed["s1"]["outcome"], "pr")
        self.assertEqual(self.state.processed["s1"]["ref"], f"#{gh.created[0]['number']}")

    def test_empty_message_is_noise(self) -> None:
        gh = FakeGhClient()
        summary = self.run_pipeline([bug_submission("s1", "   ")], gh)
        self.assertEqual(summary["results"][0]["outcome"], "noise")
        self.assertEqual(gh.created, [])


class RenderingTest(unittest.TestCase):
    def test_issue_body_has_zero_pii_fenced_untrusted_block_and_markers(self) -> None:
        token = synthetic_token()
        sub = make_feedback_submission(
            submission_id="s1",
            message=f"Crash on save. My email {SYNTHETIC_EMAIL} token {token}",
            category="bug",
            route="/home",
            context={"route": "/home", "screenshot": "data:image/png;base64,AAAA", "uid": "uK9" + "mZ4xQ" * 6},
        )
        cluster = list(cluster_submissions([sub]).values())[0]
        body = render_issue_body(cluster, corroboration="reach 2 >= 2", intent="implement")
        self.assertIn(f"<!-- feedback-fingerprint:{cluster.fingerprint} -->", body)
        self.assertIn(f"<!-- healing-fingerprint:{cluster.fingerprint} -->", body)  # agent-ops healing gate accepts it
        self.assertIn("```text", body)  # fenced untrusted block
        self.assertIn("Quarantine Notice", body)
        self.assertIn("ADR 0003", body)
        self.assertIn("**Door:** two-way", body)
        self.assertIn("**Blast Radius:** low", body)
        self.assertNotIn(SYNTHETIC_EMAIL, body)
        self.assertNotIn(token, body)
        self.assertNotIn("data:image", body)
        redactor = make_redactor()
        self.assertEqual(redactor.scan(body), [])
        self.assertIsNotNone(extract_feedback_fingerprint(body))

    def test_pr_body_declares_door_blast_radius_and_cluster_evidence(self) -> None:
        sub = bug_submission("s1")
        cluster = list(cluster_submissions([sub]).values())[0]
        cluster.prior_reach = 1
        body = render_pr_body(123, cluster, corroboration="reach 2 >= threshold 2", model="mistral-large-4-0")
        self.assertIn("Closes: #123", body)
        self.assertIn("**Door:** two-way", body)
        self.assertIn("**Blast Radius:** low", body)
        self.assertIn("reach 2", body)
        self.assertIn("mistral-large-4-0", body)

    def test_count_feedback_attempts(self) -> None:
        comments = [{"body": "<!-- feedback-attempt:1 -->"}, {"body": "<!-- feedback-attempt:3 -->"}]
        self.assertEqual(count_feedback_attempts(comments), 3)
        self.assertEqual(count_feedback_attempts([]), 0)


class EndToEndFixtureTest(unittest.TestCase):
    """Firestore feedback -> intake/redaction -> deduplicated issue -> agent-ops dispatch -> idempotent rerun."""

    def test_end_to_end_synthetic_fixture(self) -> None:
        token = synthetic_token()
        docs = [
            {
                "document": {
                    "name": f"projects/p/databases/(default)/documents/feedback/f{i}",
                    "createTime": f"2026-02-01T00:00:0{i}Z",
                    "fields": {
                        "category": {"stringValue": "bug"},
                        "message": {"stringValue": f"Save button crashes. Contact {SYNTHETIC_EMAIL} token {token}"},
                        "submitted_at": {"timestampValue": f"2026-02-01T00:00:0{i}Z"},
                        "context": {"mapValue": {"fields": {
                            "route": {"stringValue": "/home"},
                            "platform": {"stringValue": "android"},
                            "screenshot": {"stringValue": "data:image/png;base64,AAAA"},
                            "uid": {"stringValue": "uK9" + "mZ4xQ" * 6},
                        }}},
                    },
                }
            }
            for i in (1, 2)
        ]
        state_path = Path(tempfile.mkdtemp()) / "state.json"
        state = FeedbackState(state_path)
        subs = poll_new_submissions(
            project_id="p", access_token="t", state=state, limit=25,
            http_post=lambda url, payload, headers: docs,
        )
        self.assertEqual(len(subs), 2)

        gh = FakeGhClient()
        summary = process_submissions(subs, gh, state, dispatch=True, threshold=2, ref="develop")
        self.assertEqual(summary["processed"], 2)
        self.assertEqual({r["outcome"] for r in summary["results"]}, {"pr"})
        self.assertEqual(len(gh.created), 1)
        issue = gh.created[0]
        self.assertEqual(len(gh.dispatched), 1)
        # Zero PII, zero attachment payloads in anything headed to GitHub.
        redactor = make_redactor()
        self.assertIn("Quarantine Notice", issue["body"])
        for body in [issue["body"], *(b for _, b in gh.added_comments)]:
            self.assertEqual(redactor.scan(body), [])
            self.assertNotIn(SYNTHETIC_EMAIL, body)
            self.assertNotIn(token, body)
            self.assertNotIn("data:image", body)
        # Dispatch targets agent-ops implement on the issue (healing_mode is added
        # by build_dispatch_command, exercised via the real dispatch helper).
        from scripts.github.healing_dispatch import build_dispatch_command
        cmd = build_dispatch_command(gh.dispatched[0][0], ref="develop", repo="o/r")
        self.assertIn("agent-ops.yml", cmd)
        self.assertIn("operation=implement", cmd)
        self.assertIn("healing_mode=true", cmd)

        # Idempotent rerun: nothing reprocessed, no new issue, no new dispatch.
        state.save()
        reloaded = FeedbackState(state_path)
        rerun = process_submissions(subs, gh, reloaded, dispatch=True, threshold=2)
        self.assertEqual(rerun["processed"], 0)
        self.assertEqual(len(gh.created), 1)
        self.assertEqual(len(gh.dispatched), 1)


if __name__ == "__main__":
    unittest.main()
