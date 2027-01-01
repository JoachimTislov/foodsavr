#!/usr/bin/env python3
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("merge_gate", ROOT / "scripts/github/merge_gate.py")
gate = importlib.util.module_from_spec(spec)
assert spec.loader is not None
sys.modules["merge_gate"] = gate
spec.loader.exec_module(gate)

NOW = datetime(2026, 11, 21, 12, 0, tzinfo=timezone.utc)


def pr(number, state="CLEAN", rollup="SUCCESS", labels=(), **kw):
    head = kw.pop("head", f"{number:07d}")
    kw.setdefault("head_time", NOW - timedelta(minutes=5))
    kw.setdefault("queue_ok", True)
    kw.setdefault("author", "owner")
    kw.setdefault("author_association", "OWNER")
    kw.setdefault("files", ["docs/guide.md"])
    kw.setdefault("changed_files", len(kw["files"]))
    kw.setdefault(
        "reviews",
        [
            {
                "state": "COMMENTED",
                "commit": head,
                "author": "github-actions[bot]",
                "bot": True,
                "author_association": "NONE",
                "body": f"<!-- agent-review: {{\"pr\": {number}, \"head_sha\": \"{head}\", \"tier\": \"deep\", \"status\": \"approved\"}} -->",
            }
        ],
    )
    return gate.PR(
        number=number,
        node_id=f"N{number}",
        title=kw.pop("title", "feat: x"),
        head=head,
        merge_state=state,
        rollup=rollup,
        labels=set(labels),
        **kw,
    )


class OfflineGitHub(gate.GitHub):
    """Base for fakes driving main(): branch heads report no GitGuardian failure, so no network call."""

    def branch_check_runs(self, branch):
        return {"check_runs": []}


def actions(prs, owner="", trusted_bots=gate.DEFAULT_TRUSTED_BOTS, history=()):
    return [
        (a, p.number)
        for a, p in gate.plan(prs, NOW, owner=owner, trusted_bots=trusted_bots, history=history).actions
    ]


def behind_stale(number, **kw):
    """BEHIND without green CI: author must rebase; the gate does not auto-update."""
    kw.setdefault("rollup", None)
    kw.setdefault("queue_ok", False)
    kw.setdefault("head_time", NOW - timedelta(hours=2))
    return pr(number, state="BEHIND", **kw)


class PlanTest(unittest.TestCase):
    def test_report_includes_review_and_threads_for_a_blocked_pr(self):
        candidate = pr(1, open_threads=2, reviews=[], state="DIRTY")
        report = gate.plan([candidate], NOW, history=[]).report[0][2]
        self.assertIn("conflicts", report)
        self.assertIn("2 unresolved review thread", report)
        self.assertTrue(gate.review_blocker(candidate, history=[]) in report)

    def test_merges_oldest_green_pr_only(self):
        self.assertEqual(actions([pr(3), pr(2)]), [("merge", 2)])

    def test_unlabeled_and_blocked_prs_are_left_alone(self):
        self.assertEqual(
            actions(
                [
                    pr(2, body="**Door:** one-way"),
                    pr(3, state="DIRTY"),
                    pr(4, open_threads=1),
                    pr(5, review_decision="CHANGES_REQUESTED"),
                    pr(6, rollup="FAILURE"),
                    pr(7, draft=True),
                    pr(8, fork=True),
                    pr(9, threads_truncated=True),
                ]
            ),
            [],
        )

    def test_only_trusted_authors_can_auto_merge(self):
        untrusted = [
            pr(1, author="stranger", author_association="NONE"),
            pr(2, author="driveby", author_association="CONTRIBUTOR"),
            pr(3, author="newcomer", author_association="FIRST_TIME_CONTRIBUTOR"),
            pr(4, author="", author_association="OWNER"),
            pr(5, author="rogue-app", bot=True, author_association="NONE"),
            pr(6, author="owner", fork=True, author_association="OWNER"),
        ]
        self.assertEqual(actions(untrusted, owner="owner"), [])
        result = gate.plan(untrusted, NOW, owner="owner")
        self.assertTrue(all(state == "untrusted" for _, state, _ in result.report))

        trusted = [
            pr(10, author="owner", author_association="NONE"),
            pr(11, author="org-member", author_association="MEMBER"),
            pr(12, author="teammate", author_association="COLLABORATOR"),
            # The PR author never attests its own change, so another trusted bot reviews it.
            pr(
                13,
                author="github-actions",
                bot=True,
                author_association="NONE",
                reviews=[{
                    "state": "COMMENTED",
                    "commit": "0000013",
                    "author": "dependabot[bot]",
                    "bot": True,
                    "author_association": "NONE",
                    "body": '<!-- agent-review: {"pr": 13, "head_sha": "0000013", "tier": "deep", "status": "approved"} -->',
                }],
            ),
            pr(14, author="foodsavr-agent", bot=True, author_association="NONE"),
        ]
        bots = gate.DEFAULT_TRUSTED_BOTS | {"foodsavr-agent"}
        self.assertEqual(actions([trusted[0]], owner="owner"), [("merge", 10)])
        self.assertEqual(actions([trusted[1]], owner="owner"), [("merge", 11)])
        self.assertEqual(actions([trusted[2]], owner="owner"), [("merge", 12)])
        self.assertEqual(actions([trusted[3]], owner="owner"), [("merge", 13)])
        self.assertEqual(actions([trusted[4]], owner="owner"), [])
        self.assertEqual(actions([trusted[4]], owner="owner", trusted_bots=bots), [("merge", 14)])

    def test_dependabot_major_is_owner_merge_and_drafts_are_skipped(self):
        major = pr(24, author="dependabot[bot]", bot=True, title="bump pkg from 1.2.3 to 2.0.0", reviews=[])
        draft = pr(22, draft=True)
        result = gate.plan([major, draft], NOW, owner="owner")
        self.assertEqual(result.actions, [])
        self.assertEqual([(n, state) for n, state, _ in result.report], [(24, "owner merge")])
        self.assertIn("dependabot-major", result.report[0][2])

    def test_truncated_review_threads_block_merge(self):
        truncated = pr(30, threads_truncated=True)
        result = gate.plan([truncated], NOW, owner="owner")
        self.assertEqual(result.actions, [])
        self.assertEqual(
            result.report,
            [(30, "blocked", "review threads truncated (>100); resolve or inspect manually")],
        )

    def test_dependabot_bot_suffix_normalized_for_opt_in_and_rebase(self):
        dep = pr(
            31,
            labels=(),
            author="dependabot[bot]",
            bot=True,
            title="bump a from 1.2.3 to 1.2.4",
            reviews=[],
        )
        self.assertTrue(dep.dependabot)
        self.assertEqual(actions([dep], owner="owner"), [("merge", 31)])
        dep_labeled = pr(
            32,
            author="dependabot[bot]",
            bot=True,
            title="bump a from 1.2.3 to 1.2.4",
            files=["pubspec.lock"],
            reviews=[],
        )
        # Exempt tier requires no agent review attestation
        self.assertEqual(actions([dep_labeled], owner="owner"), [("merge", 32)])

    def test_adaptive_review_tier_and_head_sha_binding_enforced(self):
        # Missing review on fast-tier PR blocks merge
        no_review = pr(40, files=["docs/readme.md"], reviews=[])
        res_missing = gate.plan([no_review], NOW, owner="owner")
        self.assertEqual(res_missing.actions, [])
        self.assertIn("missing required fast review attestation", res_missing.report[0][2])

        # Stale review from older commit SHA blocks merge
        stale = pr(
            41,
            head="bbbbbbb",
            files=["docs/readme.md"],
            reviews=[
                {
                    "state": "COMMENTED",
                    "commit": "aaaaaaa",
                    "author": "github-actions[bot]",
                    "bot": True,
                    "author_association": "NONE",
                    "body": '<!-- agent-review: {"pr": 41, "head_sha": "aaaaaaa", "tier": "fast", "status": "approved"} -->',
                }
            ],
        )
        res_stale = gate.plan([stale], NOW, owner="owner")
        self.assertEqual(res_stale.actions, [])
        self.assertIn("stale review (attested for aaaaaaa, head is bbbbbbb)", res_stale.report[0][2])

        # Insufficient tier (fast attested, deep required for a GitHub automation change) blocks merge
        under_tiered = pr(
            42,
            head="ccccccc",
            files=["scripts/github/merge_gate.py"],
            reviews=[
                {
                    "state": "COMMENTED",
                    "commit": "ccccccc",
                    "author": "github-actions[bot]",
                    "bot": True,
                    "author_association": "NONE",
                    "body": '<!-- agent-review: {"pr": 42, "head_sha": "ccccccc", "tier": "fast", "status": "approved"} -->',
                }
            ],
        )
        res_under = gate.plan([under_tiered], NOW, owner="owner")
        self.assertEqual(res_under.actions, [])
        self.assertIn("insufficient review tier (fast < required deep", res_under.report[0][2])

        # Sufficient deep tier at exact head SHA merges cleanly
        deep_ok = pr(
            43,
            head="ddddddd",
            files=["scripts/github/merge_gate.py"],
            reviews=[
                {
                    "state": "COMMENTED",
                    "commit": "ddddddd",
                    "author": "github-actions[bot]",
                    "bot": True,
                    "author_association": "NONE",
                    "body": '<!-- agent-review: {"pr": 43, "head_sha": "ddddddd", "tier": "deep", "status": "approved"} -->',
                }
            ],
        )
        self.assertEqual(actions([deep_ok], owner="owner"), [("merge", 43)])

    def test_incident_history_escalates_required_review_tier_in_gate(self):
        # A single doc change normally needs only fast review
        fast_reviewed = pr(
            50,
            head="eeeeeee",
            files=["docs/guide.md"],
            reviews=[
                {
                    "state": "COMMENTED",
                    "commit": "eeeeeee",
                    "author": "github-actions[bot]",
                    "bot": True,
                    "author_association": "NONE",
                    "body": '<!-- agent-review: {"pr": 50, "head_sha": "eeeeeee", "tier": "fast", "status": "approved"} -->',
                }
            ],
        )
        self.assertEqual(actions([fast_reviewed], owner="owner", history=()), [("merge", 50)])

        # With a prior incident on docs/guide.md recommending deep tier, fast review is blocked
        incident_history = [
            {
                "type": "incident",
                "incident_id": "inc-50",
                "files": ["docs/guide.md"],
                "areas": ["docs"],
                "original_review_tier": "fast",
                "recommended_tier": "deep",
            }
        ]
        res_escalated = gate.plan([fast_reviewed], NOW, owner="owner", history=incident_history)
        self.assertEqual(res_escalated.actions, [])
        self.assertIn(
            "insufficient review tier (fast < required deep (escalated by incident history)",
            res_escalated.report[0][2],
        )

    def test_non_required_failure_or_pending_check_blocks_merge(self):
        self.assertEqual(actions([pr(1, state="UNSTABLE", rollup="FAILURE")]), [])
        self.assertEqual(actions([pr(1, state="UNSTABLE")]), [("merge", 1)])
        self.assertEqual(actions([pr(1, rollup="PENDING", state="BLOCKED")]), [])

    def test_merges_pr409_shape_cancelled_hold_superseded_by_label_run(self):
        from test_checks import pr409_sequence

        rollup = gate.rollup_state(pr409_sequence())
        self.assertEqual(rollup, "SUCCESS")
        self.assertEqual(actions([pr(409, rollup=rollup)]), [("merge", 409)])

    def test_merges_green_behind_pr_without_updating_first(self):
        result = gate.plan([pr(1, state="BEHIND")], NOW, history=[])
        self.assertEqual([(a, p.number) for a, p in result.actions], [("merge", 1)])
        self.assertIn("rebase-merge", result.report[0][2])

    def test_dirty_pr_is_never_merged_even_when_checks_are_green(self):
        self.assertEqual(actions([pr(1, state="DIRTY")]), [])

    def test_waits_for_queue_validation_before_merging(self):
        waiting = pr(1, queue_ok=False, head_time=NOW - timedelta(hours=2), ready_at=NOW - timedelta(minutes=2))
        self.assertEqual(actions([waiting, behind_stale(2)]), [])
        timed_out = pr(1, queue_ok=False, head_time=NOW - timedelta(hours=2), ready_at=NOW - timedelta(minutes=20))
        # Non-green BEHIND is left to the author; the gate does not auto-update it.
        self.assertEqual(actions([timed_out, behind_stale(2)]), [])

    def test_non_green_behind_is_not_auto_updated(self):
        result = gate.plan([behind_stale(2), behind_stale(1)], NOW, history=[])
        self.assertEqual(result.actions, [])
        self.assertTrue(all(s == "blocked" for _, s, _ in result.report))
        self.assertTrue(all("rebase is required but is not a gate fix" in d for _, _, d in result.report))

    def test_waits_while_behind_pr_runs_checks(self):
        pending = pr(1, state="BEHIND", rollup="PENDING", queue_ok=False)
        result = gate.plan([pending], NOW, history=[])
        self.assertEqual(result.actions, [])
        self.assertEqual(result.report[0][1], "in flight")

    def test_holds_ready_pr_while_up_to_date_pr_validates(self):
        self.assertEqual(actions([pr(2, files=[]), pr(1, state="BLOCKED", rollup="PENDING")]), [])
        self.assertEqual(actions([pr(2, files=["lib/a.dart"]), pr(1, state="BLOCKED", rollup="PENDING")]), [])

    def test_out_of_scope_merge_is_not_held(self):
        self.assertEqual(actions([pr(2, files=["docs/a.md"]), pr(1, state="BLOCKED", rollup="PENDING")]), [("merge", 2)])

    def test_stalled_behind_checks_stay_author_owned(self):
        stalled = pr(2, state="BLOCKED", rollup="PENDING", head_time=NOW - timedelta(hours=2))
        self.assertEqual(actions([behind_stale(1), stalled]), [])

    def test_green_dependabot_behind_merges_even_when_rebase_was_refused(self):
        # Rebase-merge of a green head does not need Dependabot to rewrite the branch.
        refused = pr(
            1,
            state="BEHIND",
            author="dependabot",
            bot=True,
            rebase_refused=True,
            rebase_requested=NOW - timedelta(minutes=5),
        )
        self.assertEqual(actions([refused]), [("merge", 1)])

    def test_human_named_dependabot_is_not_dependabot(self):
        fork = pr(1, labels=(), author="dependabot", fork=True, title="bump a from 1.0.0 to 1.0.1")
        self.assertEqual(actions([fork]), [])

    def test_fork_dependabot_bot_is_never_opted_in_or_merged(self):
        spoofed = pr(1, labels=(), author="dependabot", bot=True, fork=True, title="bump a from 1.0.0 to 1.0.1")
        self.assertEqual(actions([spoofed]), [])

    def test_dependabot_minor_and_patch_follow_the_rules_and_major_is_owner_merge(self):
        def bot(n, title, **kw):
            return pr(n, author="dependabot", bot=True, title=title, reviews=[], files=["pubspec.lock"], **kw)

        result = gate.plan(
            [
                bot(1, "bump a from 1.2.3 to 1.2.4"),
                bot(2, "bump b from 1.2.3 to 1.3.0"),
                bot(3, "bump c from 1.2.3 to 2.0.0"),
                bot(4, "bump d from 0.2.0 to 0.3.0"),
            ],
            NOW,
        )
        self.assertEqual([(a, p.number) for a, p in result.actions], [("merge", 1)])
        states = {n: state for n, state, _ in result.report}
        self.assertEqual(states, {1: "merge", 2: "queued", 3: "owner merge", 4: "owner merge"})


class ReviewModeTest(unittest.TestCase):
    """AUTO_MERGE and AGENT_REVIEW pick integration and reviews (#921); AUTO_MERGE off merges nothing."""

    def merges(self, candidate, auto_merge=True, require_attestation=True):
        result = gate.plan([candidate], NOW, history=[], auto_merge=auto_merge,
                           require_attestation=require_attestation)
        return [(a, p.number) for a, p in result.actions] == [("merge", candidate.number)]

    def test_switch_values_resolve_to_one_state(self):
        for value in (None, "", "false", "FALSE", "False"):
            with self.subTest(value=value):
                self.assertEqual(gate.auto_merge_state(value), "off")
                self.assertEqual(gate.agent_review_state(value), "off")
        for value in ("true", "TRUE", "1", "yes", "on"):
            with self.subTest(value=value):
                self.assertEqual(gate.auto_merge_state(value), "on")
                self.assertEqual(gate.agent_review_state(value), "on")

    def test_active_risk_bypass_defaults_an_unset_auto_merge_on(self):
        # #921: an active RISK_BYPASS defaults unset AUTO_MERGE on; only an explicit false pauses.
        for value in (None, ""):
            with self.subTest(value=value):
                self.assertEqual(gate.auto_merge_state(value, bypass_active=True), "defaulted-on")
        self.assertEqual(gate.auto_merge_state("false", bypass_active=True), "off")
        self.assertEqual(gate.auto_merge_state("true", bypass_active=True), "on")

    def test_attestation_required_mode_blocks_a_missing_attestation(self):
        for value in ("true", "1", "yes"):
            with self.subTest(value=value):
                self.assertFalse(self.merges(pr(1, reviews=[]), require_attestation=gate.agent_review_state(value) == "on"))

    def test_auto_merge_without_agent_review_merges_green_without_an_attestation(self):
        candidate = pr(1, reviews=[])
        self.assertTrue(self.merges(candidate, require_attestation=False))
        result = gate.plan([candidate], NOW, history=[], auto_merge=True, require_attestation=False)
        self.assertEqual(result.report[0][1], "merge")

    def test_auto_merge_off_merges_nothing_and_reports_each_ready_pr(self):
        ready = [pr(1), pr(2, reviews=[]), pr(3, state="BEHIND"), pr(4, body="**Door:** one-way")]
        result = gate.plan([*ready, pr(5, draft=True)], NOW, history=[], auto_merge=False, bypass_ceiling="medium")
        self.assertEqual(result.actions, [])
        self.assertEqual([(n, state) for n, state, _ in result.report],
                         [(1, "paused"), (2, "paused"), (3, "paused"), (4, "paused")])
        train = gate.plan_train(ready, ["merge-train/pr-1"], history=[], auto_merge=False)
        self.assertEqual((train.slots, train.delete_refs), ([], ["merge-train/pr-1"]))

    def test_summary_names_the_switches(self):
        text = gate.summarize([], [], auto_merge="on", agent_review="off")
        self.assertIn("**Auto-merge:** `on` (`AUTO_MERGE`)", text)
        self.assertIn("**Agent review:** `off` (`AGENT_REVIEW`)", text)
        self.assertNotIn("Auto-merge", gate.summarize([], []))
        self.assertNotIn("Agent review", gate.summarize([], []))

    def test_old_review_variables_are_ignored(self):
        source = Path(gate.__file__).read_text()
        for name in ("SELF_MANAGED" + "_MERGE", "AGENT_AUTO_REVIEW" + "_ENABLED", "AUTO" + "_REVIEW"):
            self.assertNotIn(name, source)

    def test_structural_blockers_stay(self):
        cases = {
            "unresolved review thread": {"open_threads": 1},
            "check failed": {"rollup": "FAILURE"},
            "conflicts": {"state": "DIRTY"},
            "changes requested": {"review_decision": "CHANGES_REQUESTED"},
            "fork": {"fork": True},
            "not trusted": {"author": "stranger", "author_association": "NONE"},
            "agent run did not finish": {"body": "Closes: #1\n\n<!-- agent-run: incomplete -->\n"},
        }
        for reason, kwargs in cases.items():
            with self.subTest(reason):
                candidate = pr(1, **kwargs)
                self.assertFalse(self.merges(candidate, require_attestation=False))
                report = gate.plan([candidate], NOW, history=[], auto_merge=True, require_attestation=False).report[0][2]
                self.assertIn(reason, report)

    def test_human_tier_holds_are_owner_merge(self):
        for kwargs in (
            {"labels": ("review/human",)},
            {"labels": ("door/one-way",)},
            {"files_truncated": True},
            {"changed_files": 101},
        ):
            with self.subTest(**{k: str(v) for k, v in kwargs.items()}):
                candidate = pr(1, **kwargs)
                self.assertFalse(self.merges(candidate, require_attestation=False))
                result = gate.plan([candidate], NOW, history=[], auto_merge=True, require_attestation=False)
                self.assertEqual(result.report[0][1], "owner merge")
                self.assertEqual(gate.plan_train([candidate], [], history=[], auto_merge=True).slots, [])

    def test_running_review_is_waited_for(self):
        candidate = pr(1, reviews=[], state="BEHIND", review_running=True, review_started_at=NOW)
        result = gate.plan([candidate], NOW, history=[], auto_merge=True, require_attestation=True)
        self.assertEqual(result.actions, [])
        self.assertEqual(result.report[0][1], "in flight")
        self.assertTrue(result.report[0][2].startswith("Agent review running"))

    def test_running_review_does_not_hold_a_merge_without_the_attestation(self):
        candidate = pr(1, reviews=[], review_running=True, review_started_at=NOW)
        result = gate.plan([candidate], NOW, history=[], auto_merge=True, require_attestation=False)
        self.assertEqual([(a, p.number) for a, p in result.actions], [("merge", 1)])


class LabelFreeGateTest(unittest.TestCase):
    """#625: the gate decides from AUTO_MERGE, AGENT_REVIEW, green CI, resolved threads and the owner-merge rules."""

    def plan(self, *prs, auto_merge=True, require_attestation=True, bypass_ceiling=None):
        return gate.plan(list(prs), NOW, history=[], auto_merge=auto_merge,
                         require_attestation=require_attestation, bypass_ceiling=bypass_ceiling)

    def test_green_ready_pr_with_a_passing_attestation_merges_with_no_label(self):
        candidate = pr(1)
        self.assertEqual(candidate.labels, set())
        self.assertEqual([(a, p.number) for a, p in self.plan(candidate).actions], [("merge", 1)])

    def test_a_draft_does_not_merge(self):
        result = self.plan(pr(1, draft=True))
        self.assertEqual((result.actions, result.report), ([], []))
        self.assertEqual(gate.plan_train([pr(1, draft=True)], [], history=[]).slots, [])

    def test_an_unresolved_thread_blocks(self):
        result = self.plan(pr(1, open_threads=1))
        self.assertEqual(result.actions, [])
        self.assertEqual(result.report, [(1, "blocked", "1 unresolved review thread(s)")])

    def test_owner_merge_rules_never_merge_with_a_passing_attestation(self):
        cases = {
            "one-way-door": {"body": "**Door:** one-way"},
            "blast-radius-high": {"body": "**Blast Radius:** high - the merge gate"},
            "risk/security": {"labels": ("risk/security",)},
            "security-paths": {"files": [".github/workflows/merge-gate.yml"]},
        }
        for rule, kwargs in cases.items():
            with self.subTest(rule):
                candidate = pr(1, **kwargs)
                result = self.plan(candidate)
                self.assertEqual(result.actions, [])
                self.assertEqual(result.report[0][:2], (1, "owner merge"))
                self.assertIn(rule, result.report[0][2])
                self.assertEqual(gate.plan_train([candidate], [], history=[]).slots, [])

    def test_blast_radius_low_or_medium_merges(self):
        for radius in ("low", "medium"):
            with self.subTest(radius):
                result = self.plan(pr(1, body=f"**Blast Radius:** {radius} - docs"))
                self.assertEqual([(a, p.number) for a, p in result.actions], [("merge", 1)])

    def test_no_code_path_reads_an_owner_approved_review(self):
        approval = {"state": "APPROVED", "commit": "0000001", "author": "owner", "bot": False,
                    "author_association": "OWNER", "body": "LGTM"}
        self.assertEqual(self.plan(pr(1, reviews=[approval])).actions, [])
        self.assertNotIn("APPROVED", Path(gate.__file__).read_text())

    def test_no_labels_freeze_or_priority_remain(self):
        source = Path(gate.__file__).read_text()
        for word in ("merge/" + "auto", "merge/" + "priority", "merge/" + "freeze", "MERGE_GATE_" + "FREEZE", "--freeze"):
            self.assertNotIn(word, source)
        with redirect_stdout(io.StringIO()), mock.patch("sys.stderr", io.StringIO()), self.assertRaises(SystemExit):
            gate.main(["--repo", "owner/repo", "--freeze", "all"])

    def test_the_queue_is_oldest_first(self):
        self.assertEqual([(a, p.number) for a, p in self.plan(pr(9), pr(3)).actions], [("merge", 3)])

    def test_green_owner_merge_pr_behind_develop_is_ready_for_the_owner(self):
        # Green BEHIND: owner rebase-and-merges; the gate does not rewrite the branch first.
        result = self.plan(pr(1, state="BEHIND", body="**Door:** one-way"))
        self.assertEqual(result.actions, [])
        self.assertEqual(result.report[0][:2], (1, "owner merge"))
        self.assertIn("ready at 0000001: the owner merges directly", result.report[0][2])

    def test_owner_merge_pr_behind_without_green_ci_is_left_to_the_owner(self):
        result = self.plan(behind_stale(1, body="**Door:** one-way"))
        self.assertEqual(result.actions, [])
        self.assertEqual(result.report[0][:2], (1, "owner merge"))
        self.assertIn("rebase is required but is not a gate fix", result.report[0][2])

    def test_green_owner_merge_pr_reports_it_is_ready_for_the_owner(self):
        result = self.plan(pr(1, body="**Blast Radius:** high - the gate"))
        self.assertEqual(result.actions, [])
        self.assertEqual(result.report, [(1, "owner merge",
                                          "blast-radius-high (PR declares a high blast radius); "
                                          "ready at 0000001: the owner merges directly")])

    def test_owner_merge_pr_names_its_remaining_blocker_and_is_not_rebased(self):
        result = self.plan(pr(1, state="BEHIND", open_threads=2, labels=("risk/security",)))
        self.assertEqual(result.actions, [])
        self.assertEqual(result.report[0][1], "owner merge")
        self.assertIn("remaining: 2 unresolved review thread(s)", result.report[0][2])

    def test_owner_merge_pr_is_not_rebased_across_a_running_review(self):
        candidate = pr(1, state="BEHIND", labels=("risk/security",), review_running=True, review_started_at=NOW)
        result = self.plan(candidate)
        self.assertEqual(result.actions, [])
        self.assertIn("Agent review running", result.report[0][2])

    def test_owner_merge_pr_validating_does_not_hold_a_ready_merge(self):
        owner_pr = pr(1, state="BLOCKED", rollup="PENDING", files=["lib/a.dart"], labels=("risk/security",))
        ready = pr(2, files=["lib/b.dart"])
        result = self.plan(owner_pr, ready)
        self.assertEqual([(a, p.number) for a, p in result.actions], [("merge", 2)])
        self.assertEqual({n: s for n, s, _ in result.report}[1], "owner merge")

    def test_normal_green_behind_merges_before_an_older_owner_merge_pr(self):
        owner_pr = pr(1, state="BEHIND", labels=("risk/security",))
        normal = pr(2, state="BEHIND", files=["lib/b.dart"])
        result = self.plan(owner_pr, normal)
        self.assertEqual([(a, p.number) for a, p in result.actions], [("merge", 2)])

    def test_owner_merge_pr_checks_running_do_not_block_a_normal_green_behind_merge(self):
        owner_pr = pr(1, state="BLOCKED", rollup="PENDING", labels=("risk/security",))
        normal = pr(2, state="BEHIND", files=["lib/b.dart"])
        result = self.plan(owner_pr, normal)
        self.assertEqual([(a, p.number) for a, p in result.actions], [("merge", 2)])

    def test_owner_merge_pr_review_running_does_not_auto_update_a_stale_behind_pr(self):
        owner_pr = pr(1, state="CLEAN", labels=("risk/security",), review_running=True, review_started_at=NOW)
        normal = behind_stale(2, files=["lib/b.dart"])
        result = self.plan(owner_pr, normal)
        self.assertEqual(result.actions, [])
        self.assertEqual({n: s for n, s, _ in result.report}[2], "blocked")

    def test_non_green_owner_merge_behind_never_gets_a_gate_update(self):
        owner_pr = behind_stale(1, labels=("risk/security",))
        validating = pr(2, state="BLOCKED", rollup="PENDING", files=["lib/b.dart"])
        self.assertEqual(self.plan(owner_pr, validating).actions, [])
        other_owner = pr(2, state="BLOCKED", rollup="PENDING", labels=("risk/security",))
        self.assertEqual(self.plan(owner_pr, other_owner).actions, [])
        self.assertEqual(self.plan(owner_pr).actions, [])

    def test_auto_merge_off_updates_nothing(self):
        result = self.plan(behind_stale(1, labels=("risk/security",)), auto_merge=False)
        self.assertEqual(result.actions, [])
        self.assertEqual(result.report[0][1], "paused")

    def test_gate_and_pr_review_read_one_rules_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "owner-merge.json"
            path.write_text(json.dumps({"rules": [
                {"id": "docs", "reason": "docs are owner merge here", "paths": ["docs/"], "severity": "high"},
            ]}), encoding="utf-8")
            rules = gate.pr_review.load_owner_merge_rules(path)
            with mock.patch.object(gate.pr_review, "OWNER_MERGE_RULES", rules):
                result = self.plan(pr(1, files=["docs/guide.md"]))
                classification = gate.pr_review.classify_pr(number=1, author="owner", author_association="OWNER",
                                                            files=["docs/guide.md"], history=[])
        self.assertEqual(result.report[0][:2], (1, "owner merge"))
        self.assertIn("docs are owner merge here", result.report[0][2])
        self.assertEqual(classification.to_dict()["owner_merge"], ["docs"])
        self.assertEqual(gate.pr_review.DEFAULT_OWNER_MERGE, ROOT / ".agents/reviews/owner-merge.json")


class SupersessionTest(unittest.TestCase):
    def run_(self, id, status="in_progress", event="workflow_run", actor="owner"):
        return {"id": id, "status": status, "event": event, "actor": {"login": actor}}

    def test_newest_run_acts_after_older_ones(self):
        self.assertEqual(gate.supersession([self.run_(5), self.run_(7)], 5), "exit")
        self.assertEqual(gate.supersession([self.run_(5), self.run_(7)], 7), "wait")
        self.assertIsNone(gate.supersession([self.run_(5, "completed"), self.run_(7)], 7))

    def test_runs_that_never_execute_the_gate_are_ignored(self):
        runs = [self.run_(9, event="pull_request_target"), self.run_(8, actor="dependabot[bot]"), self.run_(5)]
        self.assertIsNone(gate.supersession(runs, 5))


class ParseTest(unittest.TestCase):
    def test_rollup_state(self):
        run = lambda status, conclusion=None: {
            "__typename": "CheckRun",
            "name": "c",
            "status": status,
            "conclusion": conclusion,
        }
        self.assertIsNone(gate.rollup_state([]))
        self.assertEqual(gate.rollup_state([run("COMPLETED", "SUCCESS"), run("QUEUED")]), "PENDING")
        self.assertEqual(gate.rollup_state([run("COMPLETED", "CANCELLED"), run("QUEUED")]), "FAILURE")
        self.assertEqual(
            gate.rollup_state([run("COMPLETED", "NEUTRAL"), {"__typename": "StatusContext", "state": "EXPECTED"}]),
            "PENDING",
        )

    def test_queue_check_state_ignores_skipped_runs_and_untrusted_apps(self):
        self.assertEqual(gate.queue_check_state([
            {"__typename": "CheckRun", "name": gate.QUEUE_CHECK, "status": "COMPLETED", "conclusion": "SKIPPED"},
        ]), (False, False))
        self.assertEqual(gate.queue_check_state([
            {"__typename": "CheckRun", "name": gate.QUEUE_CHECK, "status": "COMPLETED", "conclusion": "SUCCESS",
             "checkSuite": {"app": {"slug": "evil-app"}}},
        ]), (False, False))
        self.assertEqual(gate.queue_check_state([
            {"__typename": "CheckRun", "name": gate.QUEUE_CHECK, "status": "COMPLETED", "conclusion": "SUCCESS",
             "checkSuite": {"app": {"slug": "github-actions"}}},
        ]), (True, False))

    def test_trusted_bot_set_normalizes_suffix(self):
        bots = gate.trusted_bot_set(["My-Agent[bot]"])
        self.assertIn("my-agent", bots)
        self.assertIn("dependabot", bots)
        self.assertIn("github-actions", bots)

    def test_security_label_and_sensitive_paths_block_auto_merge(self):
        self.assertEqual(actions([
            pr(1, labels=("risk/security",)),
            pr(2, files=["infra/terraform/main.tf"]),
            pr(3, files=[".github/workflows/pull-request.yml"]),
            pr(4, files=[".agents/policies/default.json"]),
        ]), [])

    def test_from_node(self):
        node = {
            "id": "N",
            "number": 9,
            "title": "t",
            "body": None,
            "isDraft": False,
            "isCrossRepository": False,
            "mergeStateStatus": "BEHIND",
            "authorAssociation": "CONTRIBUTOR",
            "reviewDecision": None,
            "headRefOid": "abc",
            "additions": 12,
            "deletions": 3,
            "changedFiles": 1,
            "author": {"__typename": "Bot", "login": "dependabot[bot]"},
            "labels": {"nodes": []},
            "files": {"pageInfo": {"hasNextPage": False}, "nodes": [{"path": "pubspec.lock"}]},
            "reviewThreads": {
                "pageInfo": {"hasNextPage": True},
                "nodes": [{"isResolved": False, "isOutdated": True}, {"isResolved": False, "isOutdated": False}],
            },
            "reviews": {
                "nodes": [
                    {
                        "state": "APPROVED",
                        "body": "LGTM",
                        "submittedAt": "2026-11-21T11:30:00Z",
                        "authorAssociation": "OWNER",
                        "commit": {"oid": "abc"},
                        "author": {"__typename": "User", "login": "owner"},
                    }
                ]
            },
            "commits": {
                "nodes": [
                    {
                        "commit": {
                            "committedDate": "2026-11-21T10:00:00Z",
                            "statusCheckRollup": {
                                "contexts": {
                                    "nodes": [
                                        {
                                            "__typename": "CheckRun",
                                            "name": "Check & Test",
                                            "status": "COMPLETED",
                                            "conclusion": "SKIPPED",
                                        },
                                        {
                                            "__typename": "CheckRun",
                                            "name": "sync",
                                            "status": "IN_PROGRESS",
                                            "conclusion": None,
                                            "checkSuite": {
                                                "workflowRun": {"workflow": {"name": "Synchronize GitHub labels"}}
                                            },
                                        },
                                        {"__typename": "StatusContext", "context": "x", "state": "SUCCESS"},
                                        {
                                            "__typename": "CheckRun",
                                            "name": "GitGuardian Security Checks",
                                            "status": "COMPLETED",
                                            "conclusion": "FAILURE",
                                            "databaseId": 901,
                                            "checkSuite": {"app": {"slug": "gitguardian"}, "workflowRun": None},
                                        },
                                    ]
                                }
                            },
                        }
                    }
                ]
            },
            "timelineItems": {"nodes": [{"__typename": "ReadyForReviewEvent", "createdAt": "2026-11-21T11:45:00Z"}]},
            "comments": {
                "nodes": [
                    {"body": "@dependabot rebase", "createdAt": "2026-11-21T11:00:00Z", "author": {"login": "owner"}},
                    {
                        "body": "Looks like this PR has been edited by someone other than Dependabot.",
                        "createdAt": "2026-11-21T11:00:05Z",
                        "author": {"login": "dependabot[bot]"},
                    },
                ]
            },
        }
        p = gate.from_node(node)
        self.assertEqual(
            (
                p.open_threads,
                p.threads_truncated,
                p.ready_at,
                p.dependabot,
                p.rollup,
                p.rebase_refused,
                p.author_association,
                p.files,
                len(p.reviews),
            ),
            (1, True, datetime(2026, 11, 21, 11, 45, tzinfo=timezone.utc), True, "SUCCESS", True, "CONTRIBUTOR",
             ["pubspec.lock"], 1),
        )
        self.assertEqual(p.rebase_requested, datetime(2026, 11, 21, 11, 0, tzinfo=timezone.utc))
        # A failed GitGuardian check is recorded for the follow-up but leaves the rollup green (#635).
        self.assertEqual(p.gitguardian_runs, (901,))


class PatchEquivalentMergeGateTest(unittest.TestCase):
    def test_needs_patch_id_only_when_prior_head_has_patch_id_attestation(self):
        old_comment = {
            "body": '<!-- agent-review: {"pr": 10, "head_sha": "oldhead", "tier": "fast", "status": "approved", "patch_id": "sha256:abc"} -->',
            "author": {"__typename": "Bot", "login": "github-actions[bot]"},
        }
        p_needs = pr(10, head="newhead", reviews=[], comments=[old_comment])
        self.assertTrue(gate.needs_patch_id(p_needs))

        p_untrusted_current = pr(
            10,
            head="newhead",
            reviews=[],
            comments=[
                old_comment,
                {
                    "body": '<!-- agent-review: {"pr": 10, "head_sha": "newhead", "tier": "deep", "status": "approved"} -->',
                    "author": {"__typename": "User", "login": "stranger"},
                    "authorAssociation": "NONE",
                },
            ],
        )
        self.assertTrue(gate.needs_patch_id(p_untrusted_current))

        p_exact = pr(10, head="oldhead", reviews=[], comments=[old_comment])
        self.assertFalse(gate.needs_patch_id(p_exact))

        p_draft = pr(10, head="newhead", draft=True, reviews=[], comments=[old_comment])
        self.assertFalse(gate.needs_patch_id(p_draft))

        p_no_patch = pr(
            10,
            head="newhead",
            reviews=[],
            comments=[
                {
                    "body": '<!-- agent-review: {"pr": 10, "head_sha": "oldhead", "tier": "fast", "status": "approved"} -->',
                    "author": {"__typename": "Bot", "login": "github-actions[bot]"},
                }
            ],
        )
        self.assertFalse(gate.needs_patch_id(p_no_patch))

    def test_populate_patch_ids_uses_immutable_compare_diff_and_fails_closed_without_base(self):
        old_comment = {
            "body": '<!-- agent-review: {"pr": 10, "head_sha": "oldhead", "tier": "fast", "status": "approved", "patch_id": "sha256:old"} -->',
            "author": {"__typename": "Bot", "login": "github-actions[bot]"},
        }
        p_with_base = pr(10, head="head123", base="base123", reviews=[], comments=[old_comment])
        p_no_base = pr(11, head="head456", base="", reviews=[], comments=[old_comment])
        gh = gate.GitHub("owner/repo", apply=False)
        calls: list[tuple[str, ...]] = []

        def fake_run(*args: str, stdin: str | None = None) -> str:
            calls.append(args)
            return "diff --git a/a.txt b/a.txt\n@@ -1 +1 @@\n-a\n+b\n"

        gh.run = fake_run  # type: ignore[method-assign]
        gh.populate_patch_ids([p_with_base, p_no_base])

        self.assertEqual(
            calls,
            [("api", "-H", "Accept: application/vnd.github.v3.diff", "repos/owner/repo/compare/base123...head123")],
        )
        self.assertIsNotNone(p_with_base.patch_id)
        self.assertIsNone(p_no_base.patch_id)

    def test_plan_merges_when_patch_id_matches_prior_approved_head(self):
        old_comment = {
            "body": '<!-- agent-review: {"pr": 12, "head_sha": "1111111", "tier": "fast", "status": "approved", "patch_id": "sha256:same"} -->',
            "author": {"__typename": "Bot", "login": "github-actions[bot]"},
        }
        # Matching patch_id passes the review gate without re-running the model
        p_ok = pr(12, head="2222222", reviews=[], comments=[old_comment], patch_id="sha256:same")
        self.assertEqual(actions([p_ok], owner="owner"), [("merge", 12)])

        # Changed patch_id stays blocked
        p_changed = pr(12, head="2222222", reviews=[], comments=[old_comment], patch_id="sha256:different")
        self.assertEqual(actions([p_changed], owner="owner"), [])

        # Missing patch_id fails closed
        p_missing = pr(12, head="2222222", reviews=[], comments=[old_comment], patch_id=None)
        self.assertEqual(actions([p_missing], owner="owner"), [])


class RaceTest(unittest.TestCase):
    def test_running_agent_review_does_not_trigger_behind_updates(self):
        reviewing = pr(1, state="CLEAN", rollup="SUCCESS", reviews=[], review_running=True)
        behind = behind_stale(2)
        result = gate.plan([reviewing, behind], NOW, owner="owner")
        self.assertEqual(result.actions, [])
        states = {n: s for n, s, _ in result.report}
        self.assertEqual(states[1], "in flight")
        self.assertEqual(states[2], "blocked")

        stalled_review = pr(
            1, state="CLEAN", rollup="SUCCESS", reviews=[], review_running=True,
            head_time=NOW - timedelta(hours=2),
        )
        self.assertEqual(actions([stalled_review, behind], owner="owner"), [])

        failed_review = pr(1, state="CLEAN", rollup="FAILURE", reviews=[], review_running=True)
        self.assertEqual(actions([failed_review, behind], owner="owner"), [])

    def test_green_behind_merges_while_another_pr_review_runs(self):
        # Same as a CLEAN ready PR: review in flight on another PR does not hold a green merge.
        reviewing = pr(1, state="CLEAN", rollup="SUCCESS", reviews=[], review_running=True)
        behind = pr(2, state="BEHIND")
        self.assertEqual(actions([reviewing, behind], owner="owner"), [("merge", 2)])

    def test_older_ready_pr_not_held_behind_newer_validating_pr(self):
        older_ready = pr(1, files=["lib/a.dart"])
        newer_validating = pr(2, state="BLOCKED", rollup="PENDING", files=["lib/b.dart"])
        self.assertEqual(actions([older_ready, newer_validating], owner="owner"), [("merge", 1)])

        # A newer ready PR is held behind an older validating one.
        self.assertEqual(actions([pr(10, files=["lib/a.dart"]), pr(5, state="BLOCKED", rollup="PENDING",
                                                                  files=["lib/p.dart"])], owner="owner"), [])


class SpeculativeMergeTrainTest(unittest.TestCase):
    def test_resolve_train_depth(self):
        self.assertEqual(gate.resolve_train_depth(None), gate.DEFAULT_TRAIN_DEPTH)
        self.assertEqual(gate.resolve_train_depth(""), gate.DEFAULT_TRAIN_DEPTH)
        self.assertEqual(gate.resolve_train_depth("0"), 0)
        self.assertEqual(gate.resolve_train_depth("2"), 2)
        self.assertEqual(gate.resolve_train_depth(99), gate.MAX_TRAIN_DEPTH)
        self.assertEqual(gate.resolve_train_depth(-3), 0)
        self.assertEqual(gate.resolve_train_depth("bogus"), 0)

    def test_train_depth_explores_when_unset_and_pins_when_set(self):
        knob = gate.tuning.knobs()["merge-train-depth"]
        day = datetime(2026, 12, 2, 12, tzinfo=timezone.utc)
        seen = {gate.train_depth_for(raw, day + timedelta(days=offset))
                for raw in ("", "explore") for offset in range(len(knob["arms"]))}
        self.assertEqual(seen, set(knob["arms"]))
        self.assertEqual(gate.train_depth_for("2", day), 2)
        self.assertEqual(gate.train_depth_for("0", day), 0)
        self.assertEqual(gate.train_depth_for("", day), gate.tuning.arm(knob, day))

    def test_plan_train_orders_oldest_first_and_deletes_stale(self):
        prs = [
            pr(12, state="BEHIND", rollup="SUCCESS"),
            pr(10, state="BEHIND", rollup="SUCCESS"),
            pr(11, state="BEHIND", rollup="SUCCESS"),
            pr(20, state="CLEAN", rollup="PENDING"),
        ]
        existing = [
            "merge-train/pr-10",  # slot 0 existing ref is retained while open
            "merge-train/pr-20",  # outside depth=2 (slots: 10, 11, 12)
            "merge-train/pr-99",  # merged/stale ref
        ]
        tp = gate.plan_train(prs, existing, depth=2, owner="owner", history=[])
        self.assertEqual([(s.pr.number, s.push) for s in tp.slots], [(10, False), (11, True), (12, True)])
        self.assertEqual(tp.delete_refs, ["merge-train/pr-20", "merge-train/pr-99"])

    def test_plan_train_depth_zero_deletes_every_ref(self):
        existing = ["merge-train/pr-10", "merge-train/pr-21"]
        disabled = gate.plan_train([pr(10, state="BEHIND")], existing, depth=0, owner="owner", history=[])
        self.assertEqual(disabled.slots, [])
        self.assertEqual(disabled.delete_refs, existing)

    def test_plan_train_excludes_unreviewed_forks_and_security_prs(self):
        unreviewed = pr(10, state="CLEAN", reviews=[])
        fork_pr = pr(11, state="CLEAN", fork=True)
        sec_pr = pr(12, state="CLEAN", labels=("risk/security",))
        ok1 = pr(13, state="CLEAN")
        ok2 = pr(14, state="BEHIND")
        tp = gate.plan_train([unreviewed, fork_pr, sec_pr, ok1, ok2], [], depth=3, owner="owner", history=[])
        self.assertEqual([(s.pr.number, s.push) for s in tp.slots], [(13, False), (14, True)])

    def test_plan_train_includes_unreviewed_prs_when_attestation_not_required(self):
        # When AGENT_REVIEW is off, the speculative merge train must still plan
        # behind PRs without an attestation comment.
        unreviewed_clean = pr(10, state="CLEAN", reviews=[])
        unreviewed_behind = pr(11, state="BEHIND", reviews=[])
        fork_pr = pr(12, state="BEHIND", fork=True, reviews=[])
        tp = gate.plan_train(
            [unreviewed_clean, unreviewed_behind, fork_pr],
            [],
            depth=3,
            owner="owner",
            history=[],
            require_attestation=False,
        )
        self.assertEqual([(s.pr.number, s.push) for s in tp.slots], [(10, False), (11, True)])

    def test_sync_train_linear_replay_idempotent_push_conflict_ejection_and_cleanup(self):
        def _git(cwd: Path, *args: str) -> str:
            res = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, check=True)
            return res.stdout.strip()

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            origin = root / "origin.git"
            seed = root / "seed"
            origin.mkdir()
            seed.mkdir()
            _git(origin, "init", "--bare")
            _git(seed, "init", "-b", "develop")
            _git(seed, "config", "user.name", "Test")
            _git(seed, "config", "user.email", "test@example.com")
            _git(seed, "remote", "add", "origin", str(origin))

            (seed / "shared.txt").write_text("base\n", encoding="utf-8")
            (seed / "other.txt").write_text("base\n", encoding="utf-8")
            _git(seed, "add", ".")
            _git(seed, "commit", "-m", "base")
            base_sha = _git(seed, "rev-parse", "HEAD")
            _git(seed, "push", "origin", "HEAD:refs/heads/develop")
            # Seed a stale train ref to verify cleanup
            _git(seed, "push", "origin", "HEAD:refs/heads/merge-train/pr-99")

            # PR #10 modifies shared.txt
            _git(seed, "checkout", "-q", "-B", "pr10", base_sha)
            (seed / "shared.txt").write_text("from-pr-10\n", encoding="utf-8")
            _git(seed, "add", "shared.txt")
            _git(seed, "commit", "-m", "pr 10")
            sha10 = _git(seed, "rev-parse", "HEAD")
            _git(seed, "push", "origin", f"{sha10}:refs/pull/10/head")

            # PR #20 conflicts with PR #10 on shared.txt
            _git(seed, "checkout", "-q", "-B", "pr20", base_sha)
            (seed / "shared.txt").write_text("from-pr-20-conflict\n", encoding="utf-8")
            _git(seed, "add", "shared.txt")
            _git(seed, "commit", "-m", "pr 20")
            sha20 = _git(seed, "rev-parse", "HEAD")
            _git(seed, "push", "origin", f"{sha20}:refs/pull/20/head")

            # PR #30 modifies other.txt (clean against PR #10!)
            _git(seed, "checkout", "-q", "-B", "pr30", base_sha)
            (seed / "other.txt").write_text("from-pr-30\n", encoding="utf-8")
            _git(seed, "add", "other.txt")
            _git(seed, "commit", "-m", "pr 30")
            sha30 = _git(seed, "rev-parse", "HEAD")
            _git(seed, "push", "origin", f"{sha30}:refs/pull/30/head")

            p10 = pr(10, head=sha10, state="CLEAN")
            p20 = pr(20, head=sha20, state="BEHIND")
            p30 = pr(30, head=sha30, state="BEHIND")
            tp = gate.plan_train([p10, p20, p30], ["merge-train/pr-99"], depth=3, owner="owner", history=[])
            gh = gate.GitHub("owner/repo", apply=True)

            notes1 = gh.sync_train(tp, remote_url=str(origin))
            self.assertTrue(any("train #20: ejected" in n for n in notes1), notes1)
            self.assertTrue(any("train #30: pushed merge-train/pr-30" in n for n in notes1), notes1)
            self.assertTrue(any("train cleanup: deleted merge-train/pr-99" in n for n in notes1), notes1)

            # Verify origin refs: pr-30 exists, pr-20 and pr-99 do not, and pr-30 is strictly linear with both changes
            refs = _git(origin, "for-each-ref", "--format=%(refname)", "refs/heads/merge-train/").splitlines()
            self.assertEqual(refs, ["refs/heads/merge-train/pr-30"])
            train30_sha = _git(origin, "rev-parse", "refs/heads/merge-train/pr-30")
            self.assertEqual(_git(origin, "show", "refs/heads/merge-train/pr-30:shared.txt"), "from-pr-10")
            self.assertEqual(_git(origin, "show", "refs/heads/merge-train/pr-30:other.txt"), "from-pr-30")
            self.assertEqual(_git(origin, "rev-list", "--merges", f"{base_sha}..{train30_sha}"), "")
            self.assertEqual(len(_git(origin, "rev-list", f"{base_sha}..{train30_sha}").splitlines()), 2)

            # Second sync with identical state must NOT push merge-train/pr-30 again
            tp2 = gate.plan_train([p10, p20, p30], ["merge-train/pr-30"], depth=3, owner="owner", history=[])
            notes2 = gh.sync_train(tp2, remote_url=str(origin))
            self.assertTrue(any("train #30: merge-train/pr-30 unchanged" in n for n in notes2), notes2)
            self.assertEqual(_git(origin, "rev-parse", "refs/heads/merge-train/pr-30"), train30_sha)

    def test_sync_train_ejects_failed_tree_without_poisoning_downstream_and_retries_on_fix(self):
        def _git(cwd: Path, *args: str) -> str:
            res = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, check=True)
            return res.stdout.strip()

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            origin = root / "origin.git"
            seed = root / "seed"
            origin.mkdir()
            seed.mkdir()
            _git(origin, "init", "--bare")
            _git(seed, "init", "-b", "develop")
            _git(seed, "config", "user.name", "Test")
            _git(seed, "config", "user.email", "test@example.com")
            _git(seed, "remote", "add", "origin", str(origin))

            (seed / "a.txt").write_text("base\n", encoding="utf-8")
            (seed / "b.txt").write_text("base\n", encoding="utf-8")
            (seed / "c.txt").write_text("base\n", encoding="utf-8")
            _git(seed, "add", ".")
            _git(seed, "commit", "-m", "base")
            base_sha = _git(seed, "rev-parse", "HEAD")
            _git(seed, "push", "origin", "HEAD:refs/heads/develop")

            _git(seed, "checkout", "-q", "-B", "pr10", base_sha)
            (seed / "a.txt").write_text("from-10\n", encoding="utf-8")
            _git(seed, "add", "a.txt")
            _git(seed, "commit", "-m", "pr 10")
            sha10 = _git(seed, "rev-parse", "HEAD")
            _git(seed, "push", "origin", f"{sha10}:refs/pull/10/head")

            _git(seed, "checkout", "-q", "-B", "pr20", base_sha)
            (seed / "b.txt").write_text("from-20-broken\n", encoding="utf-8")
            _git(seed, "add", "b.txt")
            _git(seed, "commit", "-m", "pr 20")
            sha20 = _git(seed, "rev-parse", "HEAD")
            _git(seed, "push", "origin", f"{sha20}:refs/pull/20/head")

            _git(seed, "checkout", "-q", "-B", "pr30", base_sha)
            (seed / "c.txt").write_text("from-30\n", encoding="utf-8")
            _git(seed, "add", "c.txt")
            _git(seed, "commit", "-m", "pr 30")
            sha30 = _git(seed, "rev-parse", "HEAD")
            _git(seed, "push", "origin", f"{sha30}:refs/pull/30/head")

            p10 = pr(10, head=sha10, state="CLEAN")
            p20 = pr(20, head=sha20, state="BEHIND")
            p30 = pr(30, head=sha30, state="BEHIND")
            gh = gate.GitHub("owner/repo", apply=True)

            # Initial sync pushes both merge-train/pr-20 and merge-train/pr-30 (with #20 included)
            tp1 = gate.plan_train([p10, p20, p30], [], depth=3, owner="owner", history=[])
            gh.sync_train(tp1, remote_url=str(origin))
            failed_tree20 = _git(origin, "rev-parse", "refs/heads/merge-train/pr-20^{tree}")
            self.assertEqual(_git(origin, "show", "refs/heads/merge-train/pr-30:b.txt"), "from-20-broken")

            # Next run observes merge-train/pr-20 failed at failed_tree20 -> ejects #20 from train_tip,
            # keeps tombstone ref, and replays #30 cleanly WITHOUT #20's changes!
            tp2 = gate.plan_train(
                [p10, p20, p30],
                ["merge-train/pr-20", "merge-train/pr-30"],
                depth=3,
                owner="owner",
                history=[],
            )
            notes2 = gh.sync_train(
                tp2,
                remote_url=str(origin),
                failed_train_trees={"merge-train/pr-20": failed_tree20},
            )
            self.assertTrue(any("train #20: ejected (merge-train/pr-20 failed checks" in n for n in notes2), notes2)
            self.assertTrue(any("train #30: pushed merge-train/pr-30" in n for n in notes2), notes2)
            # Tombstone ref stays present so subsequent runs remember the failed tree
            self.assertEqual(_git(origin, "rev-parse", "refs/heads/merge-train/pr-20^{tree}"), failed_tree20)
            # Downstream #30 now contains #10 + #30 only (b.txt reverted to base!)
            self.assertEqual(_git(origin, "show", "refs/heads/merge-train/pr-30:a.txt"), "from-10")
            self.assertEqual(_git(origin, "show", "refs/heads/merge-train/pr-30:b.txt"), "base")
            self.assertEqual(_git(origin, "show", "refs/heads/merge-train/pr-30:c.txt"), "from-30")

            # Once PR #20 pushes a fix (different tree), it automatically rejoins the train!
            _git(seed, "checkout", "-q", "-B", "pr20", base_sha)
            (seed / "b.txt").write_text("from-20-fixed\n", encoding="utf-8")
            _git(seed, "add", "b.txt")
            _git(seed, "commit", "-m", "pr 20 fixed")
            sha20_fixed = _git(seed, "rev-parse", "HEAD")
            _git(seed, "push", "--force", "origin", f"{sha20_fixed}:refs/pull/20/head")

            p20_fixed = pr(20, head=sha20_fixed, state="BEHIND")
            tp3 = gate.plan_train(
                [p10, p20_fixed, p30],
                ["merge-train/pr-20", "merge-train/pr-30"],
                depth=3,
                owner="owner",
                history=[],
            )
            notes3 = gh.sync_train(
                tp3,
                remote_url=str(origin),
                failed_train_trees={"merge-train/pr-20": failed_tree20},
            )
            self.assertTrue(any("train #20: pushed merge-train/pr-20" in n for n in notes3), notes3)
            self.assertEqual(_git(origin, "show", "refs/heads/merge-train/pr-30:b.txt"), "from-20-fixed")

    def test_train_ref_states_parses_graphql_prefix_and_rollup(self):
        gh = gate.GitHub("owner/repo", apply=False)
        payload = {
            "data": {
                "repository": {
                    "refs": {
                        "nodes": [
                            {
                                "name": "pr-20",
                                "prefix": "refs/heads/merge-train/",
                                "target": {
                                    "oid": "1111111",
                                    "tree": {"oid": "tree20"},
                                    "statusCheckRollup": {
                                        "contexts": {
                                            "nodes": [
                                                {
                                                    "__typename": "CheckRun",
                                                    "name": "Check & Test",
                                                    "status": "COMPLETED",
                                                    "conclusion": "FAILURE",
                                                    "startedAt": "2026-11-21T12:00:00Z",
                                                    "checkSuite": {
                                                        "app": {"slug": "github-actions"},
                                                        "workflowRun": {"databaseId": 1, "workflow": {"name": "CI"}},
                                                    },
                                                }
                                            ]
                                        }
                                    },
                                },
                            }
                        ]
                    }
                }
            }
        }
        gh.run = lambda *args, **kwargs: json.dumps(payload)  # type: ignore[method-assign]
        states = gh.train_ref_states()
        self.assertIn("merge-train/pr-20", states)
        self.assertEqual(states["merge-train/pr-20"].tree_oid, "tree20")
        self.assertEqual(states["merge-train/pr-20"].rollup, "FAILURE")


class MainReviewModeTest(unittest.TestCase):
    def run_main(self, auto_merge="true", agent_review="true", extra_env=None):
        executed = []

        class FakeGitHub(OfflineGitHub):
            def prs(self):
                return [pr(10, files=["docs/a.md"])] if not executed else []

            def populate_patch_ids(self, prs):
                pass

            def risk_bypass_value(self):
                return None, None

            def execute(self, action, p, bypass=None):
                executed.append((action, p.number))
                return "merged as abc1234"

            def train_ref_states(self):
                return {}

            def sync_train(self, train_plan, **kwargs):
                return []

        stdout = io.StringIO()
        env = {"AUTO_MERGE": auto_merge, "AGENT_REVIEW": agent_review}
        if extra_env:
            env.update(extra_env)
        with mock.patch.object(gate, "GitHub", FakeGitHub), mock.patch.object(gate, "serialize", return_value=True), \
                mock.patch.dict("os.environ", env):
            with redirect_stdout(stdout):
                rc = gate.main(["--repo", "owner/repo", "--apply"])
        return rc, executed, stdout.getvalue()

    def test_auto_merge_off_merges_nothing(self):
        for value in ("", "false"):
            with self.subTest(value=value):
                rc, executed, out = self.run_main(auto_merge=value)
                self.assertEqual((rc, executed), (0, []))
                self.assertIn("| #10 | paused |", out)
                self.assertIn("auto-merge=off", out)

    def test_auto_merge_on_merges(self):
        rc, executed, out = self.run_main()
        self.assertEqual((rc, executed), (0, [("merge", 10)]))
        self.assertIn("auto-merge=on", out)
        self.assertIn("agent-review=on", out)

    def test_agent_review_off_merges_without_an_attestation(self):
        rc, executed, out = self.run_main(agent_review="")
        self.assertEqual((rc, executed), (0, [("merge", 10)]))
        self.assertIn("agent-review=off", out)

    def test_active_risk_bypass_defaults_unset_auto_merge_on(self):
        # #921: with AUTO_MERGE unset and the ADR 0012 switch active, the gate integrates.
        for value in (None, ""):
            with self.subTest(value=value):
                executed = []
                stdout = io.StringIO()
                env = {gate.RISK_BYPASS_VAR: "medium;2999-12-31", "AGENT_REVIEW": ""}
                if value is not None:
                    env["AUTO_MERGE"] = value
                with mock.patch.object(gate, "GitHub", self._fake(executed)), \
                        mock.patch.object(gate, "serialize", return_value=True), \
                        mock.patch.dict("os.environ", env, clear=True), \
                        redirect_stdout(stdout):
                    rc = gate.main(["--repo", "owner/repo", "--apply"])
                self.assertEqual((rc, executed), (0, [("merge", 10)]))
                self.assertIn("auto-merge=defaulted-on", stdout.getvalue())

    def test_explicit_auto_merge_false_pauses_while_the_bypass_is_active(self):
        # #921: the emergency pause wins over the bypass default and prints a warning.
        executed = []
        stdout = io.StringIO()
        env = {gate.RISK_BYPASS_VAR: "medium;2999-12-31", "AUTO_MERGE": "false"}
        with mock.patch.object(gate, "GitHub", self._fake(executed)), \
                mock.patch.object(gate, "serialize", return_value=True), \
                mock.patch.dict("os.environ", env, clear=True), \
                redirect_stdout(stdout):
            rc = gate.main(["--repo", "owner/repo", "--apply"])
        self.assertEqual((rc, executed), (0, []))
        self.assertIn("| #10 | paused |", stdout.getvalue())
        self.assertIn("warning: RISK_BYPASS is active but AUTO_MERGE=false", stdout.getvalue())

    def _fake(self, executed):
        class FakeGitHub(OfflineGitHub):
            def prs(self):
                return [pr(10, files=["docs/a.md"])] if not executed else []

            def populate_patch_ids(self, prs):
                pass

            def risk_bypass_value(self):
                return os.environ.get(gate.RISK_BYPASS_VAR), None

            def execute(self, action, p, bypass=None):
                executed.append((action, p.number))
                return "merged as abc1234"

            def train_ref_states(self):
                return {}

            def sync_train(self, train_plan, **kwargs):
                return []

        return FakeGitHub

    def _quota_skipped(self, number=10, **kw):
        head = kw.pop("head", f"{number:07d}")
        extra = kw.pop("attestation_extra", "")
        return pr(
            number,
            head=head,
            files=kw.pop("files", ["docs/a.md"]),
            reviews=[{
                "state": "COMMENTED",
                "commit": head,
                "author": "github-actions[bot]",
                "bot": True,
                "author_association": "NONE",
                "body": (
                    '<!-- agent-review: {"pr": %s, "head_sha": "%s", "tier": "fast", '
                    '"status": "skipped", "reason": "quota-exhausted"%s} -->'
                ) % (number, head, extra),
            }],
            **kw,
        )

    def _run_quota_main(self, candidate, capacity=(True, "headroom on claude")):
        requested = []

        class FakeGitHub(OfflineGitHub):
            def prs(self):
                return [candidate]

            def populate_patch_ids(self, prs):
                pass

            def risk_bypass_value(self):
                return None, None

            def request_review(self, p):
                requested.append(p.number)
                return "requested adaptive review re-run"

            def train_ref_states(self):
                return {}

            def sync_train(self, train_plan, **kwargs):
                return []

        stdout = io.StringIO()
        with (mock.patch.object(gate, "GitHub", FakeGitHub),
              mock.patch.object(gate, "serialize", return_value=True),
              mock.patch.object(gate.pr_review, "review_route_has_capacity", return_value=capacity),
              mock.patch.dict("os.environ", {"AUTO_MERGE": "true", "AGENT_REVIEW": "true"})):
            with redirect_stdout(stdout):
                rc = gate.main(["--repo", "owner/repo", "--apply"])
        return rc, requested, stdout.getvalue()

    def test_quota_skipped_review_at_head_is_re_requested(self):
        # #744: skipped review at head re-requests; the report names the wait, not a silent block.
        candidate = self._quota_skipped()
        report = gate.plan([candidate], NOW, history=[]).report
        self.assertEqual(report[0][1], "blocked")
        self.assertIn("review skipped at 0000010 (quota-exhausted)", report[0][2])
        rc, requested, out = self._run_quota_main(candidate)
        self.assertEqual(rc, 0)
        self.assertEqual(requested, [10])
        self.assertIn("requested adaptive review re-run", out)
        self.assertIn("review skipped at 0000010 (quota-exhausted)", out)

    def test_quota_skipped_review_waits_when_usage_is_exhausted(self):
        candidate = self._quota_skipped()
        rc, requested, out = self._run_quota_main(
            candidate, capacity=(False, "all review providers exhausted"),
        )
        self.assertEqual((rc, requested), (0, []))
        self.assertIn("waiting on quota-skipped review (all review providers exhausted)", out)
        self.assertIn("review skipped at 0000010 (quota-exhausted)", out)

    def test_quota_skipped_review_re_requests_on_fallback_provider(self):
        rc, requested, out = self._run_quota_main(
            self._quota_skipped(), capacity=(True, "fallback provider codex"),
        )
        self.assertEqual((rc, requested), (0, [10]))
        self.assertIn("requested adaptive review re-run", out)

    def test_quota_skipped_review_in_flight_is_not_re_requested(self):
        rc, requested, out = self._run_quota_main(self._quota_skipped(review_running=True))
        self.assertEqual((rc, requested), (0, []))
        self.assertNotIn("requested adaptive review re-run", out)

    def test_quota_skipped_review_waits_for_attested_reset_without_live_headroom(self):
        reset = "2099-01-01T00:00:00+00:00"
        candidate = self._quota_skipped(attestation_extra=f', "resets_at": "{reset}"')
        rc, requested, out = self._run_quota_main(
            candidate, capacity=(True, "review workflow will select a provider"),
        )
        self.assertEqual((rc, requested), (0, []))
        self.assertIn("waiting on quota-skipped review (until 2099-01-01T00:00:00+00:00)", out)


def bypass_pr(number=1, labels=(), **kw):
    return pr(number, labels=labels, **kw)


class RiskBypassTest(unittest.TestCase):
    """ADR 0012 pre-production risk bypass in the gate (#645, #949)."""

    TODAY = NOW.date()
    VALUES = {
        "active-today": f"medium;{TODAY.isoformat()}",
        "active-future": "medium;2027-03-02",
        "active-case": "MEDIUM;2027-03-02",
        "past": f"medium;{(TODAY - timedelta(days=1)).isoformat()}",
        "unset": None,
        "empty": "",
        "no-severity": ";2027-03-02",
        "no-date": "medium;",
        "malformed-severity": "bogus;2027-03-02",
        "malformed-date": "medium;2027-13-01",
        "malformed-text": "medium;tomorrow",
        "malformed-short": "medium;2027-3-2",
        "malformed-time": "medium;2027-03-02T00:00",
    }
    LIFTED = {
        "risk/security": {"labels": ("risk/security",)},
        "security-paths": {"files": [".github/workflows/merge-gate.yml"]},
    }
    KEPT = {
        "secrets": {"files": ["scripts/secrets/rotate.py"]},
        "secrets-human": {"files": ["scripts/human/github/setup.sh"]},
        "secrets-env": {"files": ["assets/.env"]},
        "production": {"files": [".github/workflows/release.yml"]},
        "production-promote": {"files": ["scripts/github/promote_release.py"]},
        "production-infra": {"files": ["infra/terraform/gcp/main.tf"]},
        "protected-branches": {"files": ["infra/terraform/github/rulesets.tf"]},
        "protected-branches-ruleset": {"files": [".agents/github/default-branch-ruleset.json"]},
        "spec-concept": {"files": ["specs/decisions/0099-new.md"], "added_files": ["specs/decisions/0099-new.md"]},
        "files-truncated": {"files_truncated": True},
    }

    def active(self, value):
        parsed = gate.parse_risk_bypass(value, today=self.TODAY)
        return parsed[0] if parsed else None

    def merges(self, candidate, ceiling):
        result = gate.plan([candidate], NOW, history=[], auto_merge=True, require_attestation=False,
                           bypass_ceiling=ceiling)
        return [(a, p.number) for a, p in result.actions] == [("merge", candidate.number)]

    def test_switch_values(self):
        for name, value in self.VALUES.items():
            with self.subTest(name):
                parsed = gate.parse_risk_bypass(value, today=self.TODAY)
                if name.startswith("active"):
                    severity, _, until_text = value.partition(";")
                    self.assertEqual(parsed, (severity.lower(), date.fromisoformat(until_text)))
                else:
                    self.assertIsNone(parsed)

    def test_the_ceiling_is_a_ladder(self):
        # #949: each rule lifts at its own severity, so a higher ceiling lifts more.
        medium = bypass_pr(labels=("risk/security",))
        high = bypass_pr(body="**Blast Radius:** high")
        self.assertFalse(self.merges(medium, "low"))
        self.assertTrue(self.merges(medium, "medium"))
        self.assertFalse(self.merges(high, "medium"))
        self.assertTrue(self.merges(high, "high"))
        self.assertTrue(self.merges(high, "all"))

    def test_each_lifted_hold_merges_only_while_active(self):
        for hold, kwargs in self.LIFTED.items():
            for name, value in self.VALUES.items():
                with self.subTest(hold=hold, value=name):
                    candidate = bypass_pr(**kwargs)
                    self.assertEqual(self.merges(candidate, self.active(value)), name.startswith("active"))
                    if name.startswith("active"):
                        report = gate.plan([candidate], NOW, history=[], bypass_ceiling="medium").report[0][2]
                        self.assertIn(gate.RISK_BYPASS_VAR, report)
                        self.assertEqual(gate.bypassed_holds(candidate, "medium", history=[]), [hold])

    def test_kept_holds_stay_until_the_all_ceiling(self):
        for hold, kwargs in self.KEPT.items():
            candidate = bypass_pr(labels=("risk/security",), **kwargs)
            for name, value in self.VALUES.items():
                with self.subTest(hold=hold, value=name):
                    self.assertFalse(self.merges(candidate, self.active(value)))
                    report = gate.plan([candidate], NOW, history=[],
                                       bypass_ceiling=self.active(value)).report[0][2]
                    if self.active(value) is None:
                        self.assertIn("risk/security", report)
                    else:
                        self.assertIn("does not lift kept hold", report)
                        self.assertIn(hold.split("-")[0] if hold.startswith(("secrets", "production")) else
                                      hold.removesuffix("-ruleset"), report)
            # `all` accepts everything: the kept hold lifts too (#949).
            self.assertTrue(self.merges(candidate, "all"))

    def test_kept_holds_also_block_a_bypassed_one_way_door(self):
        candidate = bypass_pr(body="**Door:** one-way", files=["scripts/secrets/rotate.py"])
        self.assertFalse(self.merges(candidate, "medium"))
        label_only = bypass_pr(labels=("door/one-way",), files=["scripts/secrets/rotate.py"])
        self.assertFalse(self.merges(label_only, "medium"))

    def test_bypass_adds_no_hold_to_a_pr_without_a_lifted_hold(self):
        for kwargs in ({"files": ["assets/.env"]},
                       {"files": ["specs/new.md"], "added_files": ["specs/new.md"]}):
            for name, value in self.VALUES.items():
                with self.subTest(files=kwargs["files"], value=name):
                    self.assertTrue(self.merges(bypass_pr(**kwargs), self.active(value)))
                    self.assertTrue(self.merges(bypass_pr(**kwargs), "all"))

    def test_rules_above_the_ceiling_hold_with_any_switch_value(self):
        # #625 rules above the ceiling stay owner merge while the switch is active (#949).
        above = {
            "blast-radius-high": {"body": "**Blast Radius:** high"},
            "security-secrets": {"files": ["lib/services/firebase_auth_service.dart"]},
            "schema-data-model": {"files": ["specs/data-model.md"]},
            "human-tier": {"labels": ("risk/security", "review/human")},
        }
        for rule, kwargs in above.items():
            candidate = bypass_pr(**kwargs)
            for name, value in self.VALUES.items():
                with self.subTest(rule=rule, value=name):
                    self.assertFalse(self.merges(candidate, self.active(value)))
                    self.assertEqual(gate.plan([candidate], NOW, history=[], bypass_ceiling=self.active(value))
                                     .report[0][1], "owner merge")
            self.assertIn(rule, gate.plan([candidate], NOW, history=[], bypass_ceiling="medium").report[0][2])
            self.assertTrue(self.merges(candidate, "high"))

    def test_other_requirements_still_hold_under_the_bypass(self):
        for kwargs in (
            {"rollup": "FAILURE"},
            {"open_threads": 1},
            {"state": "DIRTY"},
            {"author": "stranger", "author_association": "NONE"},
            {"labels": ("risk/security", "review/human")},
        ):
            with self.subTest(**{k: str(v) for k, v in kwargs.items()}):
                kwargs.setdefault("labels", ("risk/security",))
                self.assertFalse(self.merges(bypass_pr(**kwargs), "medium"))

    def test_one_way_door_keeps_the_human_tier_in_auto_mode(self):
        # ADR 0012 Gate: in auto review mode the required review tier still applies, and
        # the human tier is owner merge (#625).
        for candidate in (bypass_pr(body="**Door:** one-way"), bypass_pr(labels=("door/one-way",))):
            self.assertFalse(self.merges(candidate, "medium"))
            report = gate.plan([candidate], NOW, history=[], bypass_ceiling="medium").report[0]
            self.assertEqual(report[1], "owner merge")
            self.assertIn("human-tier", report[2])
        self.assertTrue(self.merges(bypass_pr(labels=("risk/security",)), "medium"))

    def test_train_includes_bypassed_prs_only_while_active(self):
        candidate = bypass_pr(labels=("risk/security",))
        active = gate.plan_train([candidate], [], history=[], bypass_ceiling="medium")
        self.assertEqual([slot.pr.number for slot in active.slots], [1])
        self.assertEqual(gate.plan_train([candidate], [], history=[]).slots, [])

    def test_from_node_reads_added_files(self):
        node = {
            "id": "N", "number": 9, "title": "t", "body": None, "isDraft": False, "isCrossRepository": False,
            "mergeStateStatus": "CLEAN", "authorAssociation": "OWNER", "reviewDecision": None, "headRefOid": "abc",
            "author": {"__typename": "User", "login": "owner"}, "labels": {"nodes": []},
            "files": {"pageInfo": {"hasNextPage": False}, "nodes": [
                {"path": "specs/new.md", "changeType": "ADDED"},
                {"path": "specs/old.md", "changeType": "MODIFIED"},
            ]},
            "reviewThreads": {"nodes": []}, "reviews": {"nodes": []},
            "commits": {"nodes": [{"commit": {"committedDate": "2026-11-21T11:00:00Z"}}]},
            "timelineItems": {"nodes": []},
        }
        parsed = gate.from_node(node)
        self.assertEqual(parsed.added_files, ["specs/new.md"])
        self.assertEqual(gate.kept_holds(parsed), ["spec-concept"])

    def test_summary_names_an_active_bypass(self):
        from datetime import date
        text = gate.summarize([], [], bypass=("medium", date(2027, 3, 2)))
        self.assertIn("**Risk bypass active** at or below `medium` until 2027-03-02", text)
        self.assertNotIn("Risk bypass", gate.summarize([], []))


def contexts_payload(head, contexts):
    return json.dumps({"data": {"repository": {"pullRequest": {
        "headRefOid": head,
        "commits": {"nodes": [{"commit": {"statusCheckRollup": {"contexts": {
            "pageInfo": {"hasNextPage": False}, "nodes": contexts,
        }}}}]},
    }}}})


def green_run(name="Check & Test", conclusion="SUCCESS", status="COMPLETED"):
    return {
        "__typename": "CheckRun", "name": name, "status": status, "conclusion": conclusion,
        "checkSuite": {"app": {"slug": "github-actions"}, "workflowRun": {"workflow": {"name": "Pull Request"}}},
    }


class RecordingGitHub(gate.GitHub):
    def __init__(self, fail_comment=False, contexts=None, live_head=None):
        super().__init__("owner/repo", apply=True)
        self.calls = []
        self.fail_comment = fail_comment
        self.contexts = [green_run()] if contexts is None else contexts
        self.live_head = live_head

    def run(self, *args, stdin=None):
        self.calls.append(args)
        if args[:2] == ("api", "graphql") and any("statusCheckRollup" in a for a in args):
            number = int(next(a for a in args if a.startswith("number=")).split("=", 1)[1])
            return contexts_payload(self.live_head or f"{number:07d}", self.contexts)
        if args[:2] == ("pr", "view"):
            if "body" in args:
                return json.dumps({"body": ""})
            return json.dumps({"state": "MERGED", "mergeCommit": {"oid": "f" * 40}})
        if args[:2] == ("pr", "comment") and self.fail_comment:
            raise RuntimeError("gh pr failed: 502")
        if args[:2] == ("variable", "get"):
            raise RuntimeError("gh variable failed: HTTP 403")
        return ""


class ReadinessBeforeMergeTest(unittest.TestCase):
    """#635: the gate re-applies the readiness rule to the live head right before merging."""

    def merges(self, gh):
        return [c for c in gh.calls if c[:2] == ("pr", "merge")]

    def test_merges_when_live_head_is_ready_despite_pending_third_party_check(self):
        third_party = {"__typename": "CheckRun", "name": "Repowise review", "status": "IN_PROGRESS", "conclusion": None,
                       "checkSuite": {"app": {"slug": "repowise-bot"}, "workflowRun": None}}
        gh = RecordingGitHub(contexts=[green_run(), third_party])
        outcome = gh.execute("merge", pr(7))
        self.assertTrue(outcome.startswith("merged"), outcome)
        self.assertEqual(len(self.merges(gh)), 1)

    def test_pending_first_party_check_on_live_head_stops_the_merge(self):
        gh = RecordingGitHub(contexts=[green_run(), green_run("Web validation", None, "IN_PROGRESS")])
        outcome = gh.execute("merge", pr(7))
        self.assertTrue(outcome.startswith(gate.NOT_READY), outcome)
        self.assertIn("Pull Request / Web validation: in_progress", outcome)
        self.assertEqual(self.merges(gh), [])

    def test_moved_head_stops_the_merge(self):
        gh = RecordingGitHub(live_head="f" * 40)
        outcome = gh.execute("merge", pr(7))
        self.assertTrue(outcome.startswith(gate.NOT_READY), outcome)
        self.assertEqual(self.merges(gh), [])

    def test_new_owner_merge_rule_in_live_body_stops_the_merge(self):
        class EditedBody(RecordingGitHub):
            def run(self, *args, stdin=None):
                self.calls.append(args)
                if args[:2] == ("api", "graphql") and any("statusCheckRollup" in a for a in args):
                    number = int(next(a for a in args if a.startswith("number=")).split("=", 1)[1])
                    return contexts_payload(self.live_head or f"{number:07d}", self.contexts)
                if args[:2] == ("pr", "view") and "body" in args:
                    return json.dumps({"body": "**Blast Radius:** high"})
                if args[:2] == ("pr", "view"):
                    return json.dumps({"state": "MERGED", "mergeCommit": {"oid": "f" * 40}})
                return ""

        gh = EditedBody()
        outcome = gh.execute("merge", pr(7))
        self.assertTrue(outcome.startswith(gate.NOT_READY), outcome)
        self.assertIn("high blast radius", outcome)
        self.assertEqual(self.merges(gh), [])

    def test_not_ready_bypassed_merge_writes_no_audit(self):
        gh = RecordingGitHub(contexts=[green_run(conclusion="FAILURE")])
        outcome = gh.execute("merge", bypass_pr(7), bypass=(["risk/security"], datetime(2027, 3, 2).date()))
        self.assertTrue(outcome.startswith(gate.NOT_READY), outcome)
        self.assertFalse([c for c in gh.calls if c[:2] in {("pr", "merge"), ("pr", "comment")}])

    def test_unreadable_live_checks_raise_a_runtime_error(self):
        class Broken(RecordingGitHub):
            def run(self, *args, stdin=None):
                if args[:2] == ("api", "graphql"):
                    return json.dumps({"data": {"repository": {"pullRequest": None}}})
                return super().run(*args, stdin=stdin)

        with self.assertRaises(RuntimeError):
            Broken().execute("merge", pr(7))

    def test_branch_check_runs_reads_only_a_missing_branch_as_empty(self):
        class Failing(RecordingGitHub):
            def __init__(self, message):
                super().__init__()
                self.message = message

            def run(self, *args, stdin=None):
                raise RuntimeError(self.message)

        self.assertEqual(Failing("gh api failed: HTTP 404: Not Found").branch_check_runs("weekly"), {"check_runs": []})
        with self.assertRaises(RuntimeError):
            Failing("gh api failed: HTTP 401: Bad credentials").branch_check_runs("weekly")

    def test_main_counts_a_not_ready_skip_as_no_merge(self):
        ready_pr = pr(10, files=["docs/a.md"])
        calls = []

        class FakeGitHub(OfflineGitHub):
            def prs(self):
                return [ready_pr]


            def populate_patch_ids(self, prs):
                pass

            def risk_bypass_value(self):
                return None, None

            def execute(self, action, p, bypass=None):
                calls.append(action)
                return f"{gate.NOT_READY} at {p.head[:7]}: Pull Request / Check & Test: in_progress"

            def train_ref_states(self):
                return {}

            def sync_train(self, train_plan, **kwargs):
                return []

            def gitguardian_subjects(self, prs):
                return []

        with mock.patch.object(gate, "GitHub", FakeGitHub), mock.patch.object(gate, "serialize", return_value=True), \
                mock.patch.dict("os.environ", {"AUTO_MERGE": "true", "AGENT_REVIEW": "true"}):
            with redirect_stdout(io.StringIO()):
                rc = gate.main(["--repo", "owner/repo", "--apply"])
        self.assertEqual(rc, 0)
        self.assertEqual(calls, ["merge"])


class GitGuardianGateTest(unittest.TestCase):
    """#635: the gate step runs the GitGuardian follow-up; a flagged secret never blocks a merge."""

    def test_query_requests_check_run_ids(self):
        self.assertIn("conclusion startedAt databaseId", gate.QUERY)

    def run_main(self, follow_up):
        flagged = pr(10, files=["docs/a.md"], gitguardian_runs=(901,))
        executed = []

        class FakeGitHub(OfflineGitHub):
            def prs(self):
                return [flagged] if not executed else []


            def populate_patch_ids(self, prs):
                pass

            def risk_bypass_value(self):
                return None, None

            def execute(self, action, p, bypass=None):
                executed.append((action, p.number))
                return "merged as abc1234"

            def train_ref_states(self):
                return {}

            def sync_train(self, train_plan, **kwargs):
                return []

            def branch_check_runs(self, branch):
                return {"check_runs": []}

        stdout = io.StringIO()
        with mock.patch.object(gate, "GitHub", FakeGitHub), mock.patch.object(gate, "serialize", return_value=True), \
                mock.patch.object(gate.gitguardian_followup, "follow_up", side_effect=follow_up), \
                mock.patch.dict("os.environ", {"AUTO_MERGE": "true", "AGENT_REVIEW": "true"}):
            with redirect_stdout(stdout):
                rc = gate.main(["--repo", "owner/repo", "--apply"])
        return rc, executed, stdout.getvalue()

    def test_flagged_pr_still_merges_and_gets_a_follow_up(self):
        seen = []

        def follow_up(repo, subjects, gh, registry=None):
            seen.extend(subjects)
            return ["GitGuardian #10: opened #99"], []

        rc, executed, out = self.run_main(follow_up)
        self.assertEqual(rc, 0)
        self.assertEqual(executed, [("merge", 10)])
        self.assertEqual([(s.kind, s.ref, s.check_run_ids) for s in seen], [("pr", "#10", (901,))])
        self.assertIn("GitGuardian #10: opened #99", out)

    def test_failed_follow_up_fails_the_run_after_merging(self):
        def follow_up(repo, subjects, gh, registry=None):
            return [], ["#10: gh api failed: 403"]

        rc, executed, out = self.run_main(follow_up)
        self.assertEqual(rc, 1)
        self.assertEqual(executed, [("merge", 10)])
        self.assertIn("GitGuardian follow-up failed", out)


class RiskBypassAuditTest(unittest.TestCase):
    UNTIL = datetime(2027, 3, 2).date()

    def test_bypassed_merge_writes_event_and_comment(self):
        gh = RecordingGitHub()
        candidate = bypass_pr(7, labels=("risk/security",))
        stdout = io.StringIO()
        with redirect_stdout(stdout):
            outcome = gh.execute("merge", candidate, bypass=(["risk/security"], "medium", self.UNTIL))
        self.assertIn("lifted risk/security", outcome)
        comments = [c for c in gh.calls if c[:2] == ("pr", "comment")]
        self.assertEqual(len(comments), 1)
        body = comments[0][-1]
        self.assertIn("`risk/security`", body)
        self.assertIn("RISK_BYPASS=medium;2027-03-02", body)
        event_line = next(l for l in stdout.getvalue().splitlines() if l.startswith(gate.BYPASS_MARKER))
        event = json.loads(event_line.split(": ", 1)[1])
        self.assertEqual((event["event"], event["pr"], event["holds"], event["severity"], event["until"]),
                         ("risk-bypass", 7, ["risk/security"], "medium", "2027-03-02"))
        self.assertIn(f"<!-- {gate.BYPASS_MARKER}: ", body)

    def test_unbypassed_merge_writes_no_audit(self):
        gh = RecordingGitHub()
        gh.execute("merge", bypass_pr(7))
        self.assertFalse([c for c in gh.calls if c[:2] == ("pr", "comment")])

    def test_failed_audit_comment_fails_the_run(self):
        gh = RecordingGitHub(fail_comment=True)
        with redirect_stdout(io.StringIO()):
            with self.assertRaisesRegex(RuntimeError, "audit comment failed"):
                gh.execute("merge", bypass_pr(7), bypass=(["risk/security"], "medium", self.UNTIL))

    def test_failed_variable_lookup_is_inactive(self):
        with mock.patch.dict("os.environ", {}, clear=False):
            os.environ.pop(gate.RISK_BYPASS_VAR, None)
            value, error = RecordingGitHub().risk_bypass_value()
        self.assertIsNone(value)
        self.assertIn("403", error)
        self.assertIsNone(gate.parse_risk_bypass(value))

    def run_main(self, value):
        security_pr = bypass_pr(10, labels=("risk/security",), files=["docs/a.md"])
        executed = []

        class FakeGitHub(OfflineGitHub):
            def prs(self):
                return [security_pr] if not executed else []


            def populate_patch_ids(self, prs):
                pass

            def execute(self, action, p, bypass=None):
                executed.append((action, p.number, bypass))
                return "merged"

            def train_ref_states(self):
                return {}

            def sync_train(self, train_plan, **kwargs):
                return []

        stdout = io.StringIO()
        env = {gate.RISK_BYPASS_VAR: value, "AUTO_MERGE": "true", "AGENT_REVIEW": "true"}
        with mock.patch.object(gate, "GitHub", FakeGitHub), mock.patch.object(gate, "serialize", return_value=True), \
                mock.patch.dict("os.environ", env):
            with redirect_stdout(stdout):
                rc = gate.main(["--repo", "owner/repo", "--apply"])
        return rc, executed, stdout.getvalue()

    def test_security_pr_merges_through_the_gate_while_active(self):
        rc, executed, out = self.run_main("medium;2999-12-31")
        self.assertEqual(rc, 0)
        self.assertEqual(executed, [("merge", 10, (["risk/security"], "medium", datetime(2999, 12, 31).date()))])
        self.assertIn("risk-bypass=active", out)
        self.assertIn("**Risk bypass active** at or below `medium` until 2999-12-31", out)

    def test_security_pr_is_held_once_the_switch_expires(self):
        for value in ("medium;2000-01-01", "", "not-a-date"):
            with self.subTest(value=value):
                rc, executed, out = self.run_main(value)
                self.assertEqual(rc, 0)
                self.assertEqual(executed, [])
                self.assertIn("risk-bypass=inactive", out)
                self.assertIn("| #10 | owner merge | risk/security (PR carries risk/security); ready at 0000010: the owner merges directly |", out)


class RefusalRebaseTest(unittest.TestCase):
    """#947: the strict ruleset refuses a green BEHIND merge; the gate rebases instead of failing."""

    def run_main(self, candidate):
        executed = []
        commands = []
        rebased_branches = []

        class FakeGitHub(OfflineGitHub):
            def prs(self):
                return [candidate]

            def populate_patch_ids(self, prs):
                pass

            def risk_bypass_value(self):
                return None, None

            def execute(self, action, p, bypass=None):
                executed.append((action, p.number))
                if action == "merge":
                    raise RuntimeError(
                        "gh pr failed: X Pull request owner/repo#10 is not mergeable: "
                        "the head branch is not up to date with the base branch."
                    )
                raise AssertionError(f"unexpected action {action}")

            def rebase_branch(self, p):
                rebased_branches.append(p.number)
                return f"rebased onto develop as {p.head[:7]}"

            def request_dependabot_rebase(self, p):
                commands.append(p.number)
                return "asked Dependabot to rebase"

            def train_ref_states(self):
                return {}

            def sync_train(self, train_plan, **kwargs):
                return []

        stdout = io.StringIO()
        env = {"AUTO_MERGE": "true", "AGENT_REVIEW": "true"}
        with mock.patch.object(gate, "GitHub", FakeGitHub), \
                mock.patch.object(gate, "serialize", return_value=True), \
                mock.patch.object(gate.gitguardian_followup, "follow_up", return_value=([], [])), \
                mock.patch.dict("os.environ", env, clear=True), \
                redirect_stdout(stdout):
            rc = gate.main(["--repo", "owner/repo", "--apply"])
        return rc, executed, commands, rebased_branches, stdout.getvalue()

    def test_dependabot_push_access_refusal_counts_as_refused(self):
        # #947: Dependabot's "only users with push access" reply to a bot-posted
        # rebase command is a refusal; the next attempt takes the branch update.
        node = {
            "id": "N10",
            "number": 10,
            "title": "t",
            "body": None,
            "isDraft": False,
            "isCrossRepository": False,
            "mergeStateStatus": "BEHIND",
            "authorAssociation": "NONE",
            "reviewDecision": None,
            "headRefOid": "abc",
            "additions": 1,
            "deletions": 1,
            "changedFiles": 1,
            "author": {"__typename": "Bot", "login": "dependabot[bot]"},
            "labels": {"nodes": []},
            "files": {"pageInfo": {"hasNextPage": False}, "nodes": []},
            "reviewThreads": {"pageInfo": {"hasNextPage": False}, "nodes": []},
            "reviews": {"nodes": []},
            "commits": {"nodes": []},
            "timelineItems": {"nodes": []},
            "comments": {
                "nodes": [
                    {"body": "@dependabot rebase", "createdAt": "2026-12-19T22:32:50Z",
                     "author": {"login": "github-actions[bot]"}},
                    {
                        "body": "Sorry, only users with push access can use that command. "
                                "Try again as a user with write access.",
                        "createdAt": "2026-12-19T22:32:52Z",
                        "author": {"login": "dependabot[bot]"},
                    },
                ]
            },
        }
        parsed = gate.from_node(node)
        self.assertTrue(parsed.rebase_refused)

    def test_any_dependabot_refusal_counts_even_when_a_request_follows_it(self):
        # #947: the gate posts one rebase request per run, so a newer request
        # always trails an older refusal; the refusal must still count.
        node = {
            "id": "N10",
            "number": 10,
            "title": "t",
            "body": None,
            "isDraft": False,
            "isCrossRepository": False,
            "mergeStateStatus": "BEHIND",
            "authorAssociation": "NONE",
            "reviewDecision": None,
            "headRefOid": "abc",
            "additions": 1,
            "deletions": 1,
            "changedFiles": 1,
            "author": {"__typename": "Bot", "login": "dependabot[bot]"},
            "labels": {"nodes": []},
            "files": {"pageInfo": {"hasNextPage": False}, "nodes": []},
            "reviewThreads": {"pageInfo": {"hasNextPage": False}, "nodes": []},
            "reviews": {"nodes": []},
            "commits": {"nodes": []},
            "timelineItems": {"nodes": []},
            "comments": {
                "nodes": [
                    {"body": "Sorry, only users with push access can use that command.",
                     "createdAt": "2026-12-19T22:41:19Z", "author": {"login": "dependabot[bot]"}},
                    {"body": "@dependabot rebase", "createdAt": "2026-12-19T22:41:46Z",
                     "author": {"login": "github-actions[bot]"}},
                ]
            },
        }
        parsed = gate.from_node(node)
        self.assertTrue(parsed.rebase_refused)

    def test_dependabot_merge_requests_the_native_rebase(self):
        candidate = pr(10, files=["docs/a.md"], author="dependabot[bot]", bot=True, author_association="NONE")
        rc, executed, commands, rebased_branches, out = self.run_main(candidate)
        self.assertEqual(rc, 0)
        self.assertEqual(commands, [10])
        self.assertEqual(rebased_branches, [])
        self.assertEqual([a for a, _ in executed], ["merge", "merge"])
        self.assertIn("asked Dependabot to rebase; merges on a later run once checks are green", out)
        self.assertIn("rebase requested this run; waits for the new head's checks", out)
        self.assertNotIn("failed: gh pr failed", out)

    def test_dependabot_that_refused_rebase_gets_the_branch_update(self):
        # #947: a refusal comment newer than the last rebase request; the gate skips the command.
        candidate = pr(10, files=["docs/a.md"], author="dependabot[bot]", bot=True, author_association="NONE",
                       rebase_refused=True)
        rc, executed, commands, rebased_branches, out = self.run_main(candidate)
        self.assertEqual(rc, 0)
        self.assertEqual(commands, [])
        self.assertEqual(rebased_branches, [10])
        self.assertIn("rebased onto develop as 0000010; merges on a later run once checks are green", out)

    def test_refused_merge_rebases_via_the_branch_update(self):
        candidate = pr(10, files=["docs/a.md"])
        rc, executed, commands, rebased_branches, out = self.run_main(candidate)
        self.assertEqual(rc, 0)
        self.assertEqual(commands, [])
        self.assertEqual(rebased_branches, [10])
        self.assertIn("rebased onto develop as 0000010; merges on a later run once checks are green", out)

    def test_other_merge_failures_still_fail_the_run(self):
        candidate = pr(10, files=["docs/a.md"])

        class FakeGitHub(OfflineGitHub):
            def prs(self):
                return [candidate]

            def populate_patch_ids(self, prs):
                pass

            def risk_bypass_value(self):
                return None, None

            def execute(self, action, p, bypass=None):
                raise RuntimeError("gh pr failed: server error")

            def rebase_branch(self, p):
                raise AssertionError("a non-refusal failure must not rebase")

            def request_dependabot_rebase(self, p):
                raise AssertionError("a non-refusal failure must not request a rebase")

            def train_ref_states(self):
                return {}

            def sync_train(self, train_plan, **kwargs):
                return []

        stdout = io.StringIO()
        env = {"AUTO_MERGE": "true", "AGENT_REVIEW": "true"}
        with mock.patch.object(gate, "GitHub", FakeGitHub), \
                mock.patch.object(gate, "serialize", return_value=True), \
                mock.patch.object(gate.gitguardian_followup, "follow_up", return_value=([], [])), \
                mock.patch.dict("os.environ", env, clear=True), \
                redirect_stdout(stdout):
            rc = gate.main(["--repo", "owner/repo", "--apply"])
        self.assertEqual(rc, 1)
        self.assertIn("failed: gh pr failed: server error", stdout.getvalue())

    def test_release_gate_app_slug_is_trusted_bot(self):
        with mock.patch.dict("os.environ", {"RELEASE_GATE_APP_SLUG": "foodsavr-release-gate[bot]"}, clear=True):
            bots = gate.trusted_bot_set()
        self.assertIn("foodsavr-release-gate", bots)
        bot_pr = pr(99, author="foodsavr-release-gate[bot]", bot=True, author_association="NONE")
        self.assertTrue(gate.is_trusted_author(bot_pr, owner="owner", trusted_bots=bots))

    def test_changelog_only_files_do_not_move_scope(self):
        changelog_pr = pr(100, files=["assets/changelog/fragments/100.en.md", "assets/changelog/fragments/100.nb.md"])
        self.assertFalse(changelog_pr.moves_scope)
        logo_pr = pr(101, files=["assets/logo.png"])
        self.assertTrue(logo_pr.moves_scope)


if __name__ == "__main__":
    unittest.main()


