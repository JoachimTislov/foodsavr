#!/usr/bin/env python3
import json
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import manual_merge as mm  # noqa: E402

HEAD = "a" * 40


def run(name, conclusion="SUCCESS", status="COMPLETED", workflow="CI", started="2026-11-23T10:00:00Z"):
    return {
        "__typename": "CheckRun", "name": name, "status": status, "conclusion": conclusion,
        "startedAt": started, "checkSuite": {"app": {"slug": "github-actions"},
                                              "workflowRun": {"databaseId": 1, "workflow": {"name": workflow}}},
    }


def status(context, state):
    return {"__typename": "StatusContext", "context": context, "state": state}


def green():
    """A green head: every ruleset-required check reported green (the status as a status)."""
    return [status(name, "SUCCESS") if name == mm.VALIDATION_CONTEXT else run(name)
            for name in mm.ALWAYS_REQUIRED]


def partial_green():
    """Only the gate, the dart verdict and the Validation status reported."""
    return [run("Decide whether to run CI"), run("Check & Test"),
            status(mm.VALIDATION_CONTEXT, "SUCCESS")]


def pr(contexts, **kw):
    base = dict(number=7, state="OPEN", draft=False, base="develop", branch="feat/x", head=HEAD, author="owner",
                author_association="OWNER",
                merge_state="CLEAN", fork=False, contexts=contexts, review_decision="APPROVED",
                reviews=[{
                    "state": "COMMENTED", "body": f'<!-- agent-review: {{"pr": 7, "head_sha": "{HEAD}", '
                    f'"tier": "fast", "status": "approved"}} -->',
                    "author": {"login": "github-actions[bot]", "__typename": "Bot"},
                    "commit": {"oid": HEAD},
                }])
    base.update(kw)
    return mm.PullRequest(**base)


class DecideTest(unittest.TestCase):
    def test_green_merges(self):
        verdict = mm.decide(pr(green()), [])
        self.assertTrue(verdict.ok, verdict.blockers)
        self.assertEqual(verdict.head, HEAD)

    def test_red_required_check_refuses(self):
        contexts = [run("Decide whether to run CI"), run("Check & Test", conclusion="FAILURE"),
                    status("Validation result", "SUCCESS")]
        verdict = mm.decide(pr(contexts), [])
        self.assertFalse(verdict.ok)
        self.assertIn("required check failed: Check & Test", verdict.blockers)

    def test_red_validation_result_refuses(self):
        contexts = partial_green()[:-1] + [status(mm.VALIDATION_CONTEXT, "FAILURE")]
        self.assertFalse(mm.decide(pr(contexts), []).ok)

    def test_pending_validation_points_at_validate_command(self):
        contexts = partial_green()[:-1] + [status(mm.VALIDATION_CONTEXT, "PENDING")]
        verdict = mm.decide(pr(contexts), [])
        self.assertFalse(verdict.ok)
        self.assertTrue(any("./foodsavr pr validate --ref feat/x" in b for b in verdict.blockers))

    def test_pending_check_run_refuses(self):
        contexts = [run("Decide whether to run CI"), run("Check & Test", status="IN_PROGRESS", conclusion=None),
                    status("Validation result", "SUCCESS")]
        verdict = mm.decide(pr(contexts), [])
        self.assertIn("required check pending: Check & Test", verdict.blockers)

    def test_missing_required_check_refuses(self):
        verdict = mm.decide(pr(partial_green()[:-1]), [])
        self.assertFalse(verdict.ok)
        self.assertTrue(any("Validation result" in b for b in verdict.blockers))

    def test_ruleset_required_checks_are_added(self):
        verdict = mm.decide(pr(green()), ["Web smoke test"])
        self.assertIn("required check never reported: Web smoke test", verdict.blockers)

    def test_only_a_commit_status_satisfies_validation(self):
        # Every check run is green, yet only the commit status satisfies `Validation result`.
        checks = green()[:-1] + [run(mm.VALIDATION_CONTEXT, conclusion="SKIPPED")]
        self.assertEqual(mm.decide(pr(checks), []).states["Validation result"], "missing")
        self.assertTrue(mm.decide(pr(checks + [status(mm.VALIDATION_CONTEXT, "SUCCESS")]), []).ok)

    def test_skipped_required_check_passes(self):
        contexts = green() + [run("Web smoke test", conclusion="SKIPPED", workflow="Validation")]
        self.assertTrue(mm.decide(pr(contexts), ["Web smoke test"]).ok)

    def test_review_tier_block_requires_explicit_override(self):
        # Manual merge preserves the review safeguard unless the caller explicitly
        # authorizes the bypass.
        contexts = green() + [run("Adaptive PR review", conclusion="FAILURE", workflow="Agent review")]
        candidate = pr(contexts, reviews=[], review_decision=None)
        verdict = mm.decide(candidate, [])
        self.assertFalse(verdict.ok)
        self.assertTrue(any("review not approved" in b for b in verdict.blockers))
        override = mm.decide(candidate, [], override_review=True)
        self.assertTrue(override.ok, override.blockers)
        self.assertTrue(any("explicit authorized review override" in n for n in override.notes))

    def test_open_threads_require_explicit_override(self):
        candidate = pr(green(), open_threads=1)
        verdict = mm.decide(candidate, [])
        self.assertFalse(verdict.ok)
        self.assertIn("unresolved review thread", " ".join(verdict.blockers))
        self.assertTrue(mm.decide(candidate, [], override_review=True).ok)

    def test_failing_optional_first_party_check_refuses_and_third_party_does_not(self):
        contexts = green() + [run("Codecov", conclusion="FAILURE", workflow="CI")]
        verdict = mm.decide(pr(contexts, merge_state="UNSTABLE"), [])
        self.assertFalse(verdict.ok)
        self.assertIn("not ready: CI / Codecov: failure", verdict.blockers)
        third_party = run("GitGuardian Security Checks", conclusion="FAILURE")
        third_party["checkSuite"] = {"app": {"slug": "gitguardian"}, "workflowRun": None}
        self.assertTrue(mm.decide(pr(green() + [third_party], merge_state="UNSTABLE"), []).ok)

    def test_structural_blockers(self):
        for kw, text in (
            ({"draft": True}, "draft"),
            ({"state": "MERGED"}, "merged"),
            ({"base": "main"}, "base is main"),
            ({"fork": True}, "fork"),
            ({"merge_state": "DIRTY"}, "conflicts"),
            ({"merge_state": "UNKNOWN"}, "computing"),
            ({"merge_state": "BLOCKED"}, "branch rules"),
        ):
            with self.subTest(kw=kw):
                verdict = mm.decide(pr(green(), **kw), [])
                self.assertFalse(verdict.ok)
                self.assertTrue(any(text in b for b in verdict.blockers), verdict.blockers)

    def test_green_behind_pr_is_mergeable(self):
        # Behind with green CI merges via --rebase; no update-branch / re-validate required.
        self.assertTrue(mm.decide(pr(green(), merge_state="BEHIND"), []).ok)

    def test_pending_non_required_first_party_check_refuses(self):
        # #743: the checks.py readiness rule, not only the required checks, decides.
        contexts = green() + [run("Web validation", status="IN_PROGRESS", conclusion=None, workflow="Pull Request")]
        verdict = mm.decide(pr(contexts), [])
        self.assertFalse(verdict.ok)
        self.assertIn("not ready: Pull Request / Web validation: in_progress", verdict.blockers)

    def test_pending_third_party_check_is_allowed(self):
        third_party = run("CodeRabbit", status="IN_PROGRESS", conclusion=None)
        third_party["checkSuite"] = {"app": {"slug": "coderabbitai"}, "workflowRun": None}
        verdict = mm.decide(pr(green() + [third_party]), [])
        self.assertTrue(verdict.ok, verdict.blockers)

    def test_owner_merge_pr_requires_explicit_override(self):
        for kw in ({"labels": {"risk/security"}}, {"body": "**Door:** one-way"},
                   {"body": "**Blast Radius:** high"}, {"files": [".github/workflows/merge-gate.yml"]}):
            with self.subTest(**{k: str(v) for k, v in kw.items()}):
                candidate = pr(green(), **kw)
                verdict = mm.decide(candidate, [])
                self.assertFalse(verdict.ok)
                self.assertTrue(any(b.startswith("owner merge") for b in verdict.blockers), verdict.blockers)
                self.assertTrue(mm.decide(candidate, [], override_review=True).ok)

    def test_apply_merges_on_the_reported_head(self):
        candidate = pr(green())
        calls = []

        def fake_gh(*args):
            calls.append(args)
            if args[:2] == ("api", "user"):
                return "owner\n"
            if args[:2] == ("pr", "view"):
                return json.dumps({"state": "MERGED", "mergeCommit": {"oid": "b" * 40}})
            return "[]"

        with patch.object(mm, "fetch_pr", return_value=candidate), patch.object(mm, "gh", side_effect=fake_gh), \
                patch("sys.stdout"):
            self.assertEqual(mm.main(["--pr", "7", "--repo", "owner/repo", "--apply"]), 0)
        merge = next(c for c in calls if c[:2] == ("pr", "merge"))
        self.assertEqual(merge[merge.index("--match-head-commit") + 1], HEAD)

    def test_newer_run_supersedes_older_failure(self):
        contexts = [run("Check & Test", conclusion="FAILURE", started="2026-11-23T09:00:00Z")] + green()
        self.assertTrue(mm.decide(pr(contexts), []).ok)


class FromNodeTest(unittest.TestCase):
    def test_parses_graphql_node(self):
        node = {"number": 3, "state": "OPEN", "isDraft": False, "baseRefName": "develop", "headRefName": "b",
                "headRefOid": HEAD, "mergeStateStatus": "CLEAN", "isCrossRepository": False,
                "commits": {"nodes": [{"commit": {"statusCheckRollup": {"contexts": {"nodes": green()}}}}]}}
        parsed = mm.from_node(node, green())
        self.assertEqual(parsed.head, HEAD)
        self.assertTrue(mm.decide(parsed, [], override_review=True).ok)

    def test_no_rollup_means_nothing_reported(self):
        node = {"number": 3, "state": "OPEN", "isDraft": False, "baseRefName": "develop", "headRefOid": HEAD,
                "mergeStateStatus": "CLEAN", "isCrossRepository": False, "commits": {"nodes": [{"commit": {}}]}}
        self.assertFalse(mm.decide(mm.from_node(node, []), []).ok)

    def test_pages_through_contexts_on_the_same_head(self):
        def response(**repo):
            return json.dumps({"data": {"repository": repo}})

        def page(checks, cursor=None):
            return response(object={"statusCheckRollup": {"contexts": {
                "nodes": checks, "pageInfo": {"hasNextPage": cursor is not None, "endCursor": cursor},
            }}})

        node = {"number": 3, "state": "OPEN", "baseRefName": "develop",
                "headRefOid": HEAD, "mergeStateStatus": "CLEAN"}
        with patch.object(mm, "gh", side_effect=[response(pullRequest=node), page(green()[:4], "next"),
                                                 page(green()[4:])]) as gh:
            parsed = mm.fetch_pr("owner/repo", 3)
        self.assertEqual(parsed.head, HEAD)
        self.assertTrue(mm.decide(parsed, [], override_review=True).ok)
        first, second = [call.args for call in gh.call_args_list[1:]]
        self.assertIn(f"head={HEAD}", first)
        self.assertEqual(second, (*first, "-f", "cursor=next"))


if __name__ == "__main__":
    unittest.main()
