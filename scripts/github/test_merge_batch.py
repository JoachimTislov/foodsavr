#!/usr/bin/env python3
"""Unit and local-git integration tests for linear batch integration."""

import importlib.util
import io
import json
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/github"))
sys.path.insert(0, str(ROOT / "scripts/agents"))

import merge_batch as mb  # noqa: E402
import merge_gate as gate  # noqa: E402
import traceability as tr  # noqa: E402

NOW = datetime(2026, 11, 21, 12, 0, tzinfo=timezone.utc)


def make_pr(number, state="BEHIND", rollup="SUCCESS", **kw):
    head = kw.pop("head", f"{number:040x}")
    kw.setdefault("head_time", NOW - timedelta(minutes=5))
    kw.setdefault("queue_ok", True)
    kw.setdefault("author", "owner")
    kw.setdefault("author_association", "OWNER")
    kw.setdefault("files", ["lib/foo.dart"])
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
                "body": f'<!-- agent-review: {{"pr": {number}, "head_sha": "{head}", "tier": "deep", "status": "approved"}} -->',
            }
        ],
    )
    return gate.PR(
        number=number,
        node_id=f"N{number}",
        title=kw.pop("title", f"feat: change {number}"),
        head=head,
        merge_state=state,
        rollup=rollup,
        **kw,
    )


def make_batch_pr(number, members, *, base_sha="a" * 40, state="CLEAN", rollup="SUCCESS", author="foodsavr-release-gate[bot]", bot=True, **kw):
    manifest = mb.BatchManifest(
        version=mb.MANIFEST_VERSION,
        base_sha=base_sha,
        members=tuple(
            mb.BatchMember(number=m.number, head=m.head, commits=1, title=m.title, author=m.author)
            for m in members
        ),
    )
    body = mb.render_batch_pr_body(manifest, {m.number: m for m in members})
    branch = mb.make_batch_branch_name(base_sha, manifest.members)
    kw.setdefault("head_ref", branch)
    kw.setdefault("body", body)
    kw.setdefault("author_association", "NONE" if bot else "OWNER")
    kw.setdefault("reviews", [])
    return make_pr(number, state=state, rollup=rollup, author=author, bot=bot, **kw)


class BatchHelpersTest(unittest.TestCase):
    def test_resolve_batch_size(self):
        self.assertEqual(mb.resolve_batch_size(None), mb.DEFAULT_BATCH_SIZE)
        self.assertEqual(mb.resolve_batch_size(""), mb.DEFAULT_BATCH_SIZE)
        self.assertEqual(mb.resolve_batch_size("0"), 0)
        self.assertEqual(mb.resolve_batch_size("1"), 0)
        self.assertEqual(mb.resolve_batch_size("false"), 0)
        self.assertEqual(mb.resolve_batch_size("off"), 0)
        self.assertEqual(mb.resolve_batch_size("invalid"), 0)
        self.assertEqual(mb.resolve_batch_size("2"), 2)
        self.assertEqual(mb.resolve_batch_size("5"), 5)
        self.assertEqual(mb.resolve_batch_size("99"), mb.MAX_BATCH_SIZE)

    def test_manifest_roundtrip_and_strict_validation(self):
        manifest = mb.BatchManifest(
            version=1,
            base_sha="b" * 40,
            members=(
                mb.BatchMember(number=10, head="1" * 40, commits=2, title="feat: a", author="owner"),
                mb.BatchMember(number=11, head="2" * 40, commits=1, title="fix: b", author="owner"),
            ),
        )
        encoded = mb.format_manifest(manifest)
        parsed = mb.parse_manifest(f"hello\n{encoded}\n")
        self.assertEqual(parsed, manifest)

        # Reject single-member, duplicate-member, wrong-version, and missing base_sha.
        bad_single = '<!-- merge-batch: {"version":1,"base_sha":"abc","members":[{"number":1,"head":"aaa","commits":1}]} -->'
        bad_dup = '<!-- merge-batch: {"version":1,"base_sha":"abc","members":[{"number":1,"head":"a","commits":1},{"number":1,"head":"b","commits":1}]} -->'
        bad_ver = '<!-- merge-batch: {"version":2,"base_sha":"abc","members":[{"number":1,"head":"a","commits":1},{"number":2,"head":"b","commits":1}]} -->'
        self.assertIsNone(mb.parse_manifest(bad_single))
        self.assertIsNone(mb.parse_manifest(bad_dup))
        self.assertIsNone(mb.parse_manifest(bad_ver))
        self.assertIsNone(mb.parse_manifest("no marker"))

    def test_extract_closing_issues_ignores_code_and_comments(self):
        body = (
            "### Summary\n\n"
            "Fixes #10 and closes: #11, #12.\n"
            "Resolves #10\n"
            "```\nCloses: #999\n```\n"
            "<!-- Fixes #888 -->\n"
        )
        self.assertEqual(mb.extract_closing_issues(body), [10, 11, 12])

    def test_batch_body_copies_issues_and_satisfies_pr_template(self):
        p1 = make_pr(
            10,
            body="### Summary\n\nA\n\nCloses: #100\n\n### Verification\n\nok\n\n**Door:** two-way\n**Blast Radius:** low\n**Model-Used:** gemini-4-neon\n",
        )
        p2 = make_pr(
            11,
            body="### Summary\n\nB\n\nFixes #101, #100\n\n### Verification\n\nok\n\n**Door:** two-way\n**Blast Radius:** medium\n**Model-Used:** claude-sonnet-5-5\n",
        )
        manifest = mb.BatchManifest(
            version=1,
            base_sha="a" * 40,
            members=(
                mb.BatchMember(10, p1.head, 1, p1.title, p1.author),
                mb.BatchMember(11, p2.head, 2, p2.title, p2.author),
            ),
        )
        body = mb.render_batch_pr_body(manifest, {10: p1, 11: p2}, skipped=[(12, "conflicts with batch stack")])
        self.assertIn("Closes: #100", body)
        self.assertIn("Closes: #101", body)
        self.assertIn("**Blast Radius:** medium", body)
        self.assertIn("**Model-Used:** gemini-4-neon, claude-sonnet-5-5", body)
        self.assertIn("#12: conflicts with batch stack", body)
        self.assertEqual(tr.template_errors(body), [])

    def test_bisect_and_single_pr_fallback(self):
        prs = [make_pr(n) for n in (1, 2, 3, 4)]
        cands, _ = mb.select_batch_candidates(prs, 4, [])
        self.assertEqual([p.number for p in cands], [1, 2, 3, 4])

        # Batch of 4 failed -> bisect to left half [1, 2].
        failed_4 = mb.FailedBatch("base", tuple((p.number, p.head) for p in prs))
        cands, note = mb.select_batch_candidates(prs, 4, [failed_4])
        self.assertEqual([p.number for p in cands], [1, 2])
        self.assertIn("bisect", note)

        # Left half [1, 2] also failed at size 2 -> fall back to single-PR integration.
        failed_2 = mb.FailedBatch("base", tuple((p.number, p.head) for p in prs[:2]))
        cands, note = mb.select_batch_candidates(prs, 4, [failed_4, failed_2])
        self.assertEqual(cands, [])
        self.assertIn("single-PR", note)

        # If PR #1 pushes a new head SHA, it is fresh and eligible for batching again.
        prs_updated = [make_pr(1, head="f" * 40), *prs[1:]]
        cands, _ = mb.select_batch_candidates(prs_updated, 4, [failed_4, failed_2])
        self.assertEqual([p.number for p in cands], [1, 2, 3, 4])

        # Size-3 failure shrinks to size 2 cleanly.
        prs3 = prs[:3]
        failed_3 = mb.FailedBatch("base", tuple((p.number, p.head) for p in prs3))
        cands, _ = mb.select_batch_candidates(prs3, 4, [failed_3])
        self.assertEqual([p.number for p in cands], [1, 2])

    def test_map_landed_commits_preserves_member_order(self):
        members = (
            mb.BatchMember(10, "a" * 40, commits=2),
            mb.BatchMember(11, "b" * 40, commits=1),
            mb.BatchMember(12, "c" * 40, commits=2),
        )
        newest_first = ["c2", "c1", "b1", "a2", "a1", "older"]
        mapped = mb.map_landed_commits(newest_first, members)
        self.assertEqual(mapped, {10: ["a1", "a2"], 11: ["b1"], 12: ["c1", "c2"]})


class PlanBatchTest(unittest.TestCase):
    BATCH_BOTS = frozenset({"foodsavr-release-gate", "github-actions"})

    def test_clean_pr_merges_immediately_ahead_of_behind_batch(self):
        p1 = make_pr(1, state="BEHIND")
        p2 = make_pr(2, state="CLEAN")
        p3 = make_pr(3, state="BEHIND")
        res = gate.plan([p1, p2, p3], NOW, owner="owner", history=[], batch_size=4, batch_bots=self.BATCH_BOTS)
        self.assertEqual([(a, t.number) for a, t in res.actions], [("merge", 2)])

    def test_single_behind_pr_uses_single_path_not_batch(self):
        p1 = make_pr(1, state="BEHIND")
        res = gate.plan([p1], NOW, owner="owner", history=[], batch_size=4, batch_bots=self.BATCH_BOTS)
        self.assertEqual([(a, t.number) for a, t in res.actions], [("merge", 1)])

    def test_multiple_behind_prs_create_batch_up_to_limit(self):
        prs = [make_pr(n, state="BEHIND") for n in (1, 2, 3, 4, 5)]
        res = gate.plan(prs, NOW, owner="owner", history=[], batch_size=3, batch_bots=self.BATCH_BOTS)
        self.assertEqual(len(res.actions), 1)
        action, cands = res.actions[0]
        self.assertEqual(action, "create_batch")
        self.assertEqual([p.number for p in cands], [1, 2, 3])

    def test_active_batch_lifecycle_in_flight_merge_rebase_fail_and_drift(self):
        p1, p2, p3 = make_pr(1), make_pr(2), make_pr(3)

        # In flight: waits and reports members as batched.
        b_pending = make_batch_pr(90, [p1, p2], state="CLEAN", rollup="PENDING", queue_ok=False, queue_running=True)
        res = gate.plan([p1, p2, p3, b_pending], NOW, owner="owner", history=[], batch_size=4, batch_bots=self.BATCH_BOTS)
        self.assertEqual(res.actions, [])
        report_map = {n: s for n, s, _ in res.report}
        self.assertEqual(report_map[90], "in flight")
        self.assertEqual(report_map[1], "batched")
        self.assertEqual(report_map[2], "batched")
        self.assertEqual(report_map[3], "queued")

        # Green & CLEAN -> merge_batch.
        b_green = make_batch_pr(90, [p1, p2], state="CLEAN", rollup="SUCCESS", queue_ok=True)
        res = gate.plan([p1, p2, b_green], NOW, owner="owner", history=[], batch_size=4, batch_bots=self.BATCH_BOTS)
        self.assertEqual([(a, t.number) for a, t in res.actions], [("merge_batch", 90)])

        # Green & BEHIND -> rebase_batch.
        b_behind = make_batch_pr(90, [p1, p2], state="BEHIND", rollup="SUCCESS", queue_ok=True)
        res = gate.plan([p1, p2, b_behind], NOW, owner="owner", history=[], batch_size=4, batch_bots=self.BATCH_BOTS)
        self.assertEqual([(a, t.number) for a, t in res.actions], [("rebase_batch", 90)])

        # Failed CI -> fail_batch.
        b_fail = make_batch_pr(90, [p1, p2], state="CLEAN", rollup="FAILURE", queue_ok=False)
        res = gate.plan([p1, p2, b_fail], NOW, owner="owner", history=[], batch_size=4, batch_bots=self.BATCH_BOTS)
        self.assertEqual(res.actions[0][0], "fail_batch")
        self.assertEqual(res.actions[0][1][0].number, 90)

        # Member head moved -> close_batch.
        p1_moved = make_pr(1, head="e" * 40)
        res = gate.plan([p1_moved, p2, b_green], NOW, owner="owner", history=[], batch_size=4, batch_bots=self.BATCH_BOTS)
        self.assertEqual(res.actions[0][0], "close_batch")
        self.assertIn("#1 head moved", res.actions[0][1][1])

        # Forged batch PR by untrusted contributor -> untrusted, never merged.
        b_forged = make_batch_pr(91, [p1, p2], author="stranger", bot=False, author_association="CONTRIBUTOR")
        res = gate.plan([b_forged], NOW, owner="owner", history=[], batch_size=4, batch_bots=self.BATCH_BOTS)
        self.assertEqual(res.actions, [])
        self.assertEqual(res.report[0][1], "untrusted")

    def test_plan_train_excludes_batch_pr_and_batched_members(self):
        p1, p2, p3, p4 = make_pr(1), make_pr(2), make_pr(3), make_pr(4)
        batch_pr = make_batch_pr(90, [p1, p2], state="CLEAN", rollup="PENDING", queue_ok=False)
        tp = gate.plan_train(
            [p1, p2, p3, p4, batch_pr],
            ["merge-train/pr-1", "merge-train/pr-2", "merge-train/pr-4"],
            depth=3,
            owner="owner",
            history=[],
            batch_bots=self.BATCH_BOTS,
        )
        self.assertEqual([s.pr.number for s in tp.slots], [3, 4])
        self.assertEqual(tp.delete_refs, ["merge-train/pr-1", "merge-train/pr-2"])


class LocalGitStackingTest(unittest.TestCase):
    def _git(self, cwd: Path, *args: str) -> str:
        proc = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, f"git {' '.join(args)} failed: {proc.stderr}")
        return proc.stdout.strip()

    def _setup_repo_with_prs(self, root: Path):
        remote = root / "remote.git"
        work = root / "seed"
        self._git(root, "init", "--bare", str(remote))
        self._git(root, "init", str(work))
        self._git(work, "config", "user.name", "Author")
        self._git(work, "config", "user.email", "author@example.com")
        self._git(work, "checkout", "-b", "develop")
        (work / "shared.txt").write_text("base\n", encoding="utf-8")
        self._git(work, "add", "shared.txt")
        self._git(work, "commit", "-m", "chore: base\n\nAgent-Session: antigravity:base")
        base_v1 = self._git(work, "rev-parse", "HEAD")

        # PR 1: edits shared.txt + a.txt (based on base_v1).
        self._git(work, "checkout", "-b", "pr1", base_v1)
        (work / "shared.txt").write_text("pr1\n", encoding="utf-8")
        (work / "a.txt").write_text("a\n", encoding="utf-8")
        self._git(work, "add", "shared.txt", "a.txt")
        self._git(work, "commit", "-m", "feat: pr1\n\nAgent-Session: antigravity:s1")
        pr1_head = self._git(work, "rev-parse", "HEAD")

        # PR 2: conflicts with PR 1 on shared.txt.
        self._git(work, "checkout", "-b", "pr2", base_v1)
        (work / "shared.txt").write_text("pr2-conflict\n", encoding="utf-8")
        self._git(work, "add", "shared.txt")
        self._git(work, "commit", "-m", "feat: pr2\n\nAgent-Session: antigravity:s2")
        pr2_head = self._git(work, "rev-parse", "HEAD")

        # PR 3: disjoint file c.txt.
        self._git(work, "checkout", "-b", "pr3", base_v1)
        (work / "c.txt").write_text("c\n", encoding="utf-8")
        self._git(work, "add", "c.txt")
        self._git(work, "commit", "-m", "feat: pr3\n\nAgent-Session: antigravity:s3")
        pr3_head = self._git(work, "rev-parse", "HEAD")

        # Advance develop with an unrelated commit so all 3 PRs are BEHIND.
        self._git(work, "checkout", "develop")
        (work / "develop_only.txt").write_text("dev\n", encoding="utf-8")
        self._git(work, "add", "develop_only.txt")
        self._git(work, "commit", "-m", "chore: advance develop\n\nAgent-Session: antigravity:dev")
        dev_head = self._git(work, "rev-parse", "HEAD")

        self._git(work, "remote", "add", "origin", str(remote))
        self._git(work, "push", "origin", "develop:refs/heads/develop")
        self._git(work, "push", "origin", f"{pr1_head}:refs/pull/1/head")
        self._git(work, "push", "origin", f"{pr2_head}:refs/pull/2/head")
        self._git(work, "push", "origin", f"{pr3_head}:refs/pull/3/head")
        return remote, dev_head, pr1_head, pr2_head, pr3_head

    def test_create_batch_skips_conflicting_pr_and_preserves_linear_history(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            remote, dev_head, pr1_head, pr2_head, pr3_head = self._setup_repo_with_prs(root)

            p1 = make_pr(1, head=pr1_head, body="### Summary\n\nPR1\n\nCloses: #10\n")
            p2 = make_pr(2, head=pr2_head, body="### Summary\n\nPR2\n\nCloses: #20\n")
            p3 = make_pr(3, head=pr3_head, body="### Summary\n\nPR3\n\nCloses: #30\n")

            created_calls = []

            class FakeGH(gate.GitHub):
                def run(self, *args, stdin=None):
                    created_calls.append(args)
                    return "https://github.com/owner/repo/pull/99\n"

            gh = FakeGH("owner/repo", apply=True)
            out = gh.create_batch([p1, p2, p3], remote_url=str(remote))
            self.assertIn("https://github.com/owner/repo/pull/99", out)
            self.assertIn("#1, #3", out)
            self.assertIn("skipped #2 (conflicts with batch stack)", out)

            self.assertEqual(len(created_calls), 1)
            args = created_calls[0]
            head_branch = args[args.index("--head") + 1]
            body = args[args.index("--body") + 1]
            self.assertTrue(head_branch.startswith("integration/batch-"))
            self.assertIn("Closes: #10", body)
            self.assertIn("Closes: #30", body)
            self.assertNotIn("Closes: #20", body)

            # Verify strictly linear history and preserved Agent-Session trailers on remote branch.
            merges = self._git(remote, "rev-list", "--merges", f"{dev_head}..refs/heads/{head_branch}")
            self.assertEqual(merges, "")
            commits = self._git(remote, "rev-list", "--reverse", f"{dev_head}..refs/heads/{head_branch}").splitlines()
            self.assertEqual(len(commits), 2)
            msg1 = self._git(remote, "log", "-1", "--format=%B", commits[0])
            msg3 = self._git(remote, "log", "-1", "--format=%B", commits[1])
            self.assertIn("Agent-Session: antigravity:s1", msg1)
            self.assertIn("Agent-Session: antigravity:s3", msg3)

    def test_create_batch_falls_back_to_single_rebase_when_only_one_stacks(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            remote, _dev_head, pr1_head, pr2_head, _pr3_head = self._setup_repo_with_prs(root)
            p1 = make_pr(1, head=pr1_head)
            p2 = make_pr(2, head=pr2_head)

            rebased = []

            class FakeGH(gate.GitHub):
                def rebase_branch(self, pr):
                    rebased.append(pr.number)
                    return "rebased onto develop as abcdef1"

            gh = FakeGH("owner/repo", apply=True)
            out = gh.create_batch([p1, p2], remote_url=str(remote))
            self.assertEqual(rebased, [1])
            self.assertIn("fell back to single rebase on #1", out)


class MergeBatchAndMainBisectTest(unittest.TestCase):
    def test_merge_batch_rebase_merges_maps_shas_and_closes_source_prs(self):
        p1 = make_pr(10, head="1" * 40)
        p2 = make_pr(11, head="2" * 40)
        batch_pr = make_batch_pr(90, [p1, p2], state="CLEAN", rollup="SUCCESS", queue_ok=True)
        calls = []

        class FakeGH(gate.GitHub):
            def head_readiness(self, pr):
                return gate.Readiness(True, [])

            def run(self, *args, stdin=None):
                calls.append(args)
                if args[:2] == ("pr", "view") and "--json" in args:
                    num = int(args[2])
                    if num == 90:
                        return json.dumps({"state": "MERGED", "mergeCommit": {"oid": "deadbeef" + "0" * 32}})
                    head = p1.head if num == 10 else p2.head
                    return json.dumps({"state": "OPEN", "isDraft": False, "headRefOid": head, "body": ""})
                if args[0] == "api" and "commits?sha=" in args[1]:
                    return json.dumps([
                        {"sha": "2222222" + "0" * 33},
                        {"sha": "1111111" + "0" * 33},
                    ])
                return ""

        gh = FakeGH("owner/repo", apply=True)
        out = gh.merge_batch(batch_pr, {10: p1, 11: p2})
        self.assertIn("merged as deadbee (integrated #10, #11)", out)
        # Verify rebase merge flag was used.
        merge_cmds = [c for c in calls if c[:2] == ("pr", "merge")]
        self.assertEqual(len(merge_cmds), 1)
        self.assertIn("--rebase", merge_cmds[0])
        # Verify each source PR received a comment linking #90 and its exact landed SHA and was closed.
        comments = {int(c[2]): c[c.index("--body") + 1] for c in calls if c[:2] == ("pr", "comment")}
        self.assertIn("#90", comments[10])
        self.assertIn("`1111111`", comments[10])
        self.assertIn("#90", comments[11])
        self.assertIn("`2222222`", comments[11])
        closed = [int(c[2]) for c in calls if c[:2] == ("pr", "close")]
        self.assertEqual(closed, [10, 11])

    def test_main_bisects_failed_batch_in_same_run(self):
        prs_members = [make_pr(n, state="BEHIND") for n in (1, 2, 3, 4)]
        failed_batch_pr = make_batch_pr(90, prs_members, state="CLEAN", rollup="FAILURE", queue_ok=False)
        snapshots = [
            [*prs_members, failed_batch_pr],
            list(prs_members),
            list(prs_members),
        ]
        events = []

        class FakeGH(gate.GitHub):
            def branch_check_runs(self, branch):
                return {"check_runs": []}

            def risk_bypass_value(self):
                return None, None

            def prs(self):
                return snapshots.pop(0) if snapshots else list(prs_members)

            def failed_batches(self, batch_bots=None):
                return []

            def close_batch(self, batch_pr, reason, *, failed=False):
                events.append(("close_batch", batch_pr.number, failed))
                return f"closed failed batch #{batch_pr.number}"

            def create_batch(self, candidates, remote_url=None, token=None):
                events.append(("create_batch", [p.number for p in candidates]))
                return "opened #91"

            def train_ref_states(self):
                return {}

            def sync_train(self, train_plan, failed_train_trees=None):
                return []

        buf = io.StringIO()
        env = {
            "AUTO_MERGE": "true",
            "AGENT_REVIEW": "false",
            "RELEASE_GATE_APP_SLUG": "foodsavr-release-gate",
            "MERGE_BATCH_SIZE": "4",
            "MERGE_TRAIN_DEPTH": "0",
        }
        with mock.patch.dict("os.environ", env, clear=False), \
             mock.patch.object(gate, "GitHub", FakeGH), \
             mock.patch.object(gate, "serialize", return_value=True), \
             mock.patch.object(gate.gitguardian_followup, "follow_up", return_value=([], [])), \
             redirect_stdout(buf):
            rc = gate.main(["--repo", "owner/repo", "--apply"])
        self.assertEqual(rc, 0)
        self.assertEqual(events, [("close_batch", 90, True), ("create_batch", [1, 2])])


if __name__ == "__main__":
    unittest.main()
