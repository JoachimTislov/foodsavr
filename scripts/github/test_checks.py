#!/usr/bin/env python3
import importlib.util
import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/github"))
import checks  # noqa: E402

spec = importlib.util.spec_from_file_location("merge_gate", ROOT / "scripts/github/merge_gate.py")
gate = importlib.util.module_from_spec(spec)
assert spec.loader is not None
sys.modules["merge_gate"] = gate
spec.loader.exec_module(gate)

T0 = datetime(2026, 11, 21, 12, 0, tzinfo=timezone.utc)


def at(minutes):
    return (T0 + timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%SZ")


def run(conclusion, minutes=0, name="Check & Test", workflow="Validation", status="COMPLETED", started=True, run_id=None):
    c = {
        "__typename": "CheckRun",
        "name": name,
        "status": status,
        "conclusion": conclusion,
        "checkSuite": {"app": {"slug": "github-actions"}, "workflowRun": {"workflow": {"name": workflow}}},
    }
    if started:
        c["startedAt"] = at(minutes)
    if run_id is not None:
        c["checkSuite"]["workflowRun"]["databaseId"] = run_id
    return c


class EffectiveRunTest(unittest.TestCase):
    def state(self, *runs):
        return checks.rollup_state(list(runs))

    def test_newer_success_supersedes_cancelled(self):
        self.assertEqual(self.state(run("CANCELLED", 0), run("SUCCESS", 1)), "SUCCESS")

    def test_input_order_does_not_matter(self):
        self.assertEqual(self.state(run("SUCCESS", 1), run("CANCELLED", 0)), "SUCCESS")

    def test_newer_failure_supersedes_success(self):
        self.assertEqual(self.state(run("SUCCESS", 0), run("FAILURE", 1)), "FAILURE")

    def test_newer_success_supersedes_failure(self):
        self.assertEqual(self.state(run("FAILURE", 0), run("SUCCESS", 1)), "SUCCESS")

    def test_newer_skipped_does_not_hide_failure(self):
        self.assertEqual(self.state(run("FAILURE", 0), run("SKIPPED", 1)), "FAILURE")

    def test_newer_skipped_does_not_hide_success(self):
        self.assertEqual(self.state(run("SUCCESS", 0), run("SKIPPED", 1)), "SUCCESS")

    def test_newer_skipped_does_not_hide_cancelled(self):
        self.assertEqual(self.state(run("CANCELLED", 0), run("SKIPPED", 1)), "FAILURE")

    def test_all_skipped_uses_latest_skipped(self):
        kept = checks.effective_runs([run("SKIPPED", 0), run("SKIPPED", 2), run("SKIPPED", 1)])
        self.assertEqual([c["startedAt"] for c in kept], [at(2)])
        self.assertEqual(self.state(run("SKIPPED", 0), run("SKIPPED", 1)), "SUCCESS")

    def test_in_progress_newer_run_is_pending(self):
        self.assertEqual(self.state(run("SUCCESS", 0), run(None, 1, status="IN_PROGRESS")), "PENDING")
        self.assertEqual(self.state(run("FAILURE", 0), run(None, 1, status="QUEUED")), "PENDING")

    def test_older_in_progress_run_is_superseded(self):
        self.assertEqual(self.state(run(None, 0, status="IN_PROGRESS"), run("SUCCESS", 1)), "SUCCESS")

    def test_missing_started_at_keeps_every_run(self):
        runs = [run("CANCELLED", started=False), run("SUCCESS", started=False)]
        self.assertEqual(len(checks.effective_runs(runs)), 2)
        self.assertEqual(self.state(*runs), "FAILURE")

    def test_one_run_without_started_at_disables_selection_for_that_key(self):
        runs = [run("CANCELLED", 0, started=False), run("SUCCESS", 1)]
        self.assertEqual(self.state(*runs), "FAILURE")

    def test_same_check_name_in_different_workflows_stays_separate(self):
        self.assertEqual(self.state(run("FAILURE", 0, workflow="Validation"), run("SUCCESS", 1, workflow="CI")), "FAILURE")

    def test_different_check_names_stay_separate(self):
        self.assertEqual(self.state(run("FAILURE", 0, name="a"), run("SUCCESS", 1, name="b")), "FAILURE")

    def test_status_contexts_are_keyed_by_context_name(self):
        status = lambda ctx, state: {"__typename": "StatusContext", "context": ctx, "state": state}
        self.assertEqual(checks.rollup_state([status("x", "FAILURE"), status("y", "SUCCESS")]), "FAILURE")
        self.assertEqual(len(checks.effective_runs([status("x", "FAILURE"), status("x", "SUCCESS")])), 2)

    def test_review_verdict_status_is_informational(self):
        self.assertEqual(
            checks.rollup_state([
                {"__typename": "StatusContext", "context": "Review verdict", "state": "FAILURE"},
            ]),
            None,
        )

    def test_queue_check_uses_effective_run(self):
        q = lambda conclusion, minutes, **kw: run(conclusion, minutes, name=checks.QUEUE_CHECK, **kw)
        self.assertEqual(checks.queue_check_state([q("CANCELLED", 0), q("SUCCESS", 1)]), (True, False))
        self.assertEqual(checks.queue_check_state([q("SUCCESS", 0), q("SKIPPED", 1)]), (True, False))
        self.assertEqual(checks.queue_check_state([q("SUCCESS", 0), q(None, 1, status="IN_PROGRESS")]), (False, True))

    def test_review_check_running_tracks_active_trusted_agent_review(self):
        rev = lambda conclusion, minutes, **kw: run(conclusion, minutes, name="Adaptive PR review", workflow="Agent Ops", **kw)
        self.assertTrue(checks.review_check_running([rev(None, 1, status="IN_PROGRESS")]))
        self.assertEqual(
            checks.review_check_state([rev(None, 5, status="IN_PROGRESS")]),
            (True, T0 + timedelta(minutes=5)),
        )
        self.assertEqual(
            checks.review_check_state([rev(None, 0, status="QUEUED", started=False)]),
            (True, None),
        )
        self.assertTrue(checks.review_check_running([rev("SUCCESS", 0), rev(None, 1, status="QUEUED")]))
        self.assertEqual(
            checks.review_check_state([rev(None, 0, status="IN_PROGRESS"), rev("SUCCESS", 1)]),
            (False, None),
        )
        self.assertFalse(checks.review_check_running([run(None, 1, status="IN_PROGRESS", workflow="Validation")]))
        # Other Agent Ops jobs (implementation, audit) and the gate wake-up are not reviews.
        for name in ("Implement issue", "Collect audit metrics", "Wake the merge gate"):
            self.assertFalse(checks.review_check_running([run(None, 1, name=name, status="IN_PROGRESS", workflow="Agent Ops")]))
        # A review on a head checked before the consolidation still counts.
        self.assertTrue(checks.review_check_running([run(None, 1, name="Review PR", status="IN_PROGRESS", workflow="Agent review")]))
        untrusted = rev(None, 1, status="IN_PROGRESS")
        untrusted["checkSuite"]["app"]["slug"] = "rogue-app"
        self.assertEqual(checks.review_check_state([untrusted]), (False, None))


class JobAwareRollupTest(unittest.TestCase):
    """#496: consolidated workflows are filtered by (workflow, job), never by workflow alone."""

    def test_metadata_jobs_are_ignored(self):
        for workflow, name in (
            ("Agent Ops", "Adaptive PR review"),
            ("Agent Ops", "Record review and attest"),
            ("Agent Ops", "Wake the merge gate"),
            ("Ops & Maintenance", "Synchronize GitHub labels"),
            ("Release", "Fast-forward release channel"),
            ("Merge gate", "Integrate ready PRs"),
            ("Agent review", "publish"),
            ("Synchronize GitHub labels", "sync"),
        ):
            with self.subTest(workflow=workflow, name=name):
                self.assertIsNone(checks.rollup_state([run("FAILURE", 0, name=name, workflow=workflow)]))

    def test_operational_failures_in_shared_workflows_count(self):
        for workflow, name in (
            ("Agent Ops", "Implement issue"),
            ("Agent Ops", "Publish audit"),
            ("Ops & Maintenance", "Probe live web app"),
            ("Ops & Maintenance", "Normalize and route faults"),
            ("Release", "Build and deploy to Firebase Hosting"),
            ("Pull Request", "Check & Test"),
        ):
            with self.subTest(workflow=workflow, name=name):
                self.assertEqual(checks.rollup_state([run("FAILURE", 0, name=name, workflow=workflow)]), "FAILURE")

    def test_status_contexts_are_never_ignored(self):
        self.assertFalse(checks.is_ignored({"__typename": "StatusContext", "context": "Validation result"}))


def app_run(slug, name, conclusion, status="COMPLETED", minutes=0):
    """A check run posted by another GitHub App (no workflow run)."""
    return {
        "__typename": "CheckRun",
        "name": name,
        "status": status,
        "conclusion": conclusion,
        "startedAt": at(minutes),
        "checkSuite": {"app": {"slug": slug}, "workflowRun": None},
    }


class ReadinessTest(unittest.TestCase):
    """#635: one readiness rule for a head SHA, read from .github/check-classes.json."""

    def test_pending_third_party_check_is_ready(self):
        result = checks.readiness([run("SUCCESS"), app_run("repowise-bot", "Repowise review", None, status="IN_PROGRESS")])
        self.assertTrue(result.ready, result.blocking)
        self.assertEqual(result.blocking, [])

    def test_pending_first_party_run_is_not_ready(self):
        result = checks.readiness([run("SUCCESS", name="a"), run(None, name="Check & Test", status="IN_PROGRESS")])
        self.assertFalse(result.ready)
        self.assertEqual(result.blocking, ["Validation / Check & Test: in_progress"])

    def test_failed_advisory_job_is_ready(self):
        result = checks.readiness([run("SUCCESS"), run("FAILURE", name="Daily CI triage alert", workflow="Pull Request")])
        self.assertTrue(result.ready, result.blocking)

    def test_unclassified_check_counts_as_first_party(self):
        unknown = app_run("brand-new-app", "New scanner", None, status="QUEUED")
        self.assertEqual(checks.check_class(unknown), checks.CLASSES.default)
        self.assertTrue(checks.CLASSES.classes[checks.CLASSES.default].blocking)
        result = checks.readiness([run("SUCCESS"), unknown])
        self.assertFalse(result.ready)
        self.assertEqual(result.blocking, ["brand-new-app / New scanner: queued"])

    def test_failed_first_party_run_is_not_ready(self):
        result = checks.readiness([run("TIMED_OUT")])
        self.assertEqual(result.blocking, ["Validation / Check & Test: timed_out"])

    def test_success_skipped_and_neutral_are_green(self):
        result = checks.readiness([run("SUCCESS", name="a"), run("SKIPPED", name="b"), run("NEUTRAL", name="c")])
        self.assertTrue(result.ready)

    def test_stale_and_cancelled_first_party_runs_block(self):
        for conclusion in ("STALE", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"):
            with self.subTest(conclusion=conclusion):
                self.assertFalse(checks.readiness([run(conclusion)]).ready)

    def test_failed_or_cancelled_third_party_check_is_ignored(self):
        for conclusion in ("FAILURE", "CANCELLED"):
            with self.subTest(conclusion=conclusion):
                contexts = [run("SUCCESS"), app_run("coderabbitai", "CodeRabbit", conclusion)]
                self.assertTrue(checks.readiness(contexts).ready)
                self.assertEqual(checks.rollup_state(contexts), "SUCCESS")

    def test_failed_gitguardian_check_never_blocks(self):
        contexts = [run("SUCCESS"), app_run("gitguardian", "GitGuardian Security Checks", "FAILURE")]
        self.assertTrue(checks.readiness(contexts).ready)

    def test_pending_status_context_blocks(self):
        status = {"__typename": "StatusContext", "context": "Validation result", "state": "PENDING"}
        self.assertEqual(checks.readiness([run("SUCCESS"), status]).blocking, ["Validation result: pending"])

    def test_head_without_blocking_checks_is_not_ready(self):
        result = checks.readiness([app_run("coderabbitai", "CodeRabbit", "SUCCESS")])
        self.assertFalse(result.ready)
        self.assertEqual(result.blocking, [checks.NO_BLOCKING_CHECKS])

    def test_rollup_agrees_with_readiness(self):
        cases = [
            [run("SUCCESS"), app_run("repowise-bot", "Repowise review", None, status="IN_PROGRESS")],
            [run(None, status="IN_PROGRESS")],
            [run("FAILURE")],
            [run("SUCCESS"), run("FAILURE", name="Daily CI triage alert", workflow="Pull Request")],
        ]
        for contexts in cases:
            with self.subTest(contexts=contexts):
                self.assertEqual(checks.readiness(contexts).ready, checks.rollup_state(contexts) == "SUCCESS")


class FetchContextsTest(unittest.TestCase):
    def test_follows_pagination(self):
        import json

        pages = {
            None: ([run("SUCCESS")], True, "c1"),
            "c1": ([run("FAILURE", name="Web validation")], False, None),
        }
        seen = []

        def gh(*args):
            cursor = next((a.split("=", 1)[1] for a in args if a.startswith("cursor=")), None)
            seen.append(cursor)
            nodes, more, end = pages[cursor]
            return json.dumps({"data": {"repository": {"pullRequest": {
                "headRefOid": "abc",
                "commits": {"nodes": [{"commit": {"statusCheckRollup": {"contexts": {
                    "pageInfo": {"hasNextPage": more, "endCursor": end}, "nodes": nodes,
                }}}}]},
            }}}})

        head, contexts = checks.fetch_pr_contexts("o/r", 7, gh=gh)
        self.assertEqual((head, seen), ("abc", [None, "c1"]))
        self.assertEqual(checks.readiness(contexts).blocking, ["Validation / Web validation: failure"])


class CheckClassDataTest(unittest.TestCase):
    def test_rules_name_declared_classes(self):
        data = checks.load_classes()
        self.assertIn(data.default, data.classes)
        for rule in data.rules:
            self.assertIn(rule.cls, data.classes)

    def test_unknown_class_is_rejected(self):
        import json
        import tempfile

        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as handle:
            json.dump({"default": "first", "classes": {"first": {"blocking": True}},
                       "rules": [{"class": "nope", "app": "x"}]}, handle)
        with self.assertRaises(ValueError):
            checks.load_classes(Path(handle.name))

    def test_the_three_owner_classes(self):
        # #635 owner intent (2026-12-02): exactly first-party, third-party and advisory.
        self.assertEqual(len(checks.CLASSES.classes), 3)
        self.assertEqual(sum(c.blocking for c in checks.CLASSES.classes.values()), 1)

    def test_class_names_live_only_in_checks_and_the_data_file(self):
        names = list(checks.CLASSES.classes)
        consumers = sorted((ROOT / "scripts/github").glob("*.py")) + [ROOT / "scripts/agents/system_status.py"]
        offenders = []
        for path in consumers:
            if path.name in {"checks.py", "test_checks.py"}:
                continue
            text = path.read_text(encoding="utf-8")
            offenders += [f"{path.name}: {name}" for name in names if f'"{name}"' in text or f"'{name}'" in text]
        self.assertEqual(offenders, [])


HOLD = "Validation status (hold)"


def pr409_sequence():
    """Push starts run A (hold executes), labeling starts run B which cancels A and skips hold."""
    return [
        run("CANCELLED", 0, name=HOLD, run_id=100),
        run("SKIPPED", 2, name=HOLD, run_id=101),
        run("SUCCESS", 0, name="Detect changed areas", run_id=100),
        run("SUCCESS", 3, name="Detect changed areas", run_id=101),
        run("SUCCESS", 1, run_id=100),
        run("SUCCESS", 4, run_id=101),
    ]


class SupersededCancelledTest(unittest.TestCase):
    def test_pr409_sequence_is_success(self):
        self.assertEqual(checks.rollup_state(pr409_sequence()), "SUCCESS")
        self.assertEqual(checks.rollup_state(list(reversed(pr409_sequence()))), "SUCCESS")

    def test_cancelled_without_newer_workflow_run_fails(self):
        self.assertEqual(checks.rollup_state([run("CANCELLED", 0, run_id=100), run("SUCCESS", 1, name="b", run_id=100)]), "FAILURE")

    def test_newer_run_of_other_workflow_does_not_supersede(self):
        runs = [run("CANCELLED", 0, run_id=100), run("SUCCESS", 1, workflow="CI", run_id=200)]
        self.assertEqual(checks.rollup_state(runs), "FAILURE")

    def test_older_run_of_same_workflow_does_not_hide_cancelled(self):
        runs = [run("SUCCESS", 0, name="b", run_id=100), run("CANCELLED", 1, run_id=101)]
        self.assertEqual(checks.rollup_state(runs), "FAILURE")

    def test_failure_is_never_superseded(self):
        runs = [run("FAILURE", 0, run_id=100), run("SKIPPED", 1, run_id=101)]
        self.assertEqual(checks.rollup_state(runs), "FAILURE")

    def test_missing_run_id_keeps_old_behavior(self):
        runs = [run("CANCELLED", 0, name=HOLD), run("SKIPPED", 2, name=HOLD, run_id=101)]
        self.assertEqual(checks.rollup_state(runs), "FAILURE")


class GatePlanTest(unittest.TestCase):
    def merged(self, *contexts):
        from test_merge_gate import NOW, pr

        p = pr(7, rollup=checks.rollup_state(list(contexts)))
        return [(a, x.number) for a, x in gate.plan([p], NOW).actions]

    def test_merges_when_older_cancelled_run_is_superseded_by_success(self):
        self.assertEqual(self.merged(run("CANCELLED", 0), run("SUCCESS", 1)), [("merge", 7)])

    def test_does_not_merge_when_skipped_run_sits_on_top_of_failure(self):
        self.assertEqual(self.merged(run("FAILURE", 0), run("SKIPPED", 1)), [])

    def test_gate_query_requests_started_at(self):
        self.assertIn("conclusion startedAt", gate.QUERY)

    def test_gate_query_requests_workflow_run_id(self):
        self.assertIn("workflowRun { databaseId", gate.QUERY)


if __name__ == "__main__":
    unittest.main()
