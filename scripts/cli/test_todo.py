#!/usr/bin/env python3
"""Unit tests for `./foodsavr todo` (scripts/cli/todo.py, issue #1197)."""

from __future__ import annotations

import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CLI_DIR = Path(__file__).resolve().parent
if str(CLI_DIR) not in sys.path:
    sys.path.insert(0, str(CLI_DIR))

import common  # noqa: E402
import foodsavr  # noqa: E402
import todo  # noqa: E402


def make_pr(number, title="pr", body="", labels=(), draft=False):
    return {
        "number": number,
        "title": title,
        "body": body,
        "labels": [{"name": label} for label in labels],
        "url": f"https://example.test/pull/{number}",
        "isDraft": draft,
    }


def make_issue(number, title="issue", body="", labels=()):
    return {
        "number": number,
        "title": title,
        "body": body,
        "labels": [{"name": label} for label in labels],
        "url": f"https://example.test/issues/{number}",
    }


def fake_capture(*, prs=None, issues=None, variable=None, gh_ok=True):
    """Route gh calls to canned answers; delegate everything else (git) to the real capture_cmd."""
    real_capture = common.capture_cmd

    def _capture(argv, **kwargs):
        if argv and argv[0] == "gh":
            if not gh_ok:
                return subprocess.CompletedProcess(argv, 127, "", "gh: executable not found")
            if argv[1:3] == ["pr", "list"]:
                return subprocess.CompletedProcess(argv, 0, json.dumps(prs or []), "")
            if argv[1:3] == ["issue", "list"]:
                return subprocess.CompletedProcess(argv, 0, json.dumps(issues or []), "")
            if argv[1:3] == ["variable", "get"]:
                if variable is None:
                    return subprocess.CompletedProcess(argv, 1, "", "Unknown variable")
                return subprocess.CompletedProcess(argv, 0, variable + "\n", "")
            return subprocess.CompletedProcess(argv, 1, "", "unsupported gh call")
        return real_capture(argv, **kwargs)

    return _capture


def write_cache(root: Path, *, prs=(), issues=(), variable=None, cached_at="2026-01-01T00:00:00+00:00"):
    path = root / todo.CACHE_FILE
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps({"cachedAt": cached_at, "hierarchyVariable": variable,
                    "prs": list(prs), "issues": list(issues)}),
        encoding="utf-8",
    )


class HierarchyResolutionTest(unittest.TestCase):
    def test_parse_hierarchy_valid_dedup_case_insensitive(self):
        self.assertEqual(todo.parse_hierarchy("issues, PRS ,issues,backlog"), ("issues", "prs", "backlog"))

    def test_parse_hierarchy_rejects_unknown_and_empty(self):
        with self.assertRaisesRegex(ValueError, "unknown bucket"):
            todo.parse_hierarchy("prs,bogus")
        with self.assertRaisesRegex(ValueError, "empty hierarchy"):
            todo.parse_hierarchy(" , ,")

    def test_default_when_no_source_present(self):
        with tempfile.TemporaryDirectory() as tmp:
            hierarchy, source = todo.resolve_hierarchy(
                Path(tmp), None, env={}, offline=True, cache=None, gh_lookup=lambda root: None,
            )
        self.assertEqual(hierarchy, ("prs", "issues", "backlog"))
        self.assertEqual(source, "default")

    def test_cli_flag_wins_over_env_and_repo_variable(self):
        with tempfile.TemporaryDirectory() as tmp:
            hierarchy, source = todo.resolve_hierarchy(
                Path(tmp), "issues,prs",
                env={"TODO_HIERARCHY": "backlog"}, gh_lookup=lambda root: "prs,issues",
            )
        self.assertEqual(hierarchy, ("issues", "prs"))
        self.assertEqual(source, "cli")

    def test_invalid_cli_flag_raises_for_exit_2(self):
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(ValueError):
                todo.resolve_hierarchy(Path(tmp), "nope", env={}, gh_lookup=lambda root: None)

    def test_env_beats_repo_variable(self):
        with tempfile.TemporaryDirectory() as tmp:
            hierarchy, source = todo.resolve_hierarchy(
                Path(tmp), None,
                env={"TODO_HIERARCHY": "issues,prs"}, gh_lookup=lambda root: "backlog,prs",
            )
        self.assertEqual((hierarchy, source), (("issues", "prs"), "env"))

    def test_repo_variable_used_and_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            hierarchy, source = todo.resolve_hierarchy(
                Path(tmp), None, env={}, gh_lookup=lambda root: "backlog,issues,prs",
            )
        self.assertEqual((hierarchy, source), (("backlog", "issues", "prs"), "repo-variable"))

    def test_cached_repo_variable_used_when_offline(self):
        with tempfile.TemporaryDirectory() as tmp:
            hierarchy, source = todo.resolve_hierarchy(
                Path(tmp), None, env={}, offline=True,
                cache={"hierarchyVariable": "issues,backlog"}, gh_lookup=lambda root: "prs",
            )
        self.assertEqual((hierarchy, source), (("issues", "backlog"), "repo-variable-cache"))

    def test_policy_file_before_default(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            policy = root / todo.POLICY_FILE
            policy.parent.mkdir(parents=True)
            policy.write_text("backlog,prs\n", encoding="utf-8")
            hierarchy, source = todo.resolve_hierarchy(
                root, None, env={}, offline=True, cache=None, gh_lookup=lambda r: None,
            )
        self.assertEqual((hierarchy, source), (("backlog", "prs"), "policy-file"))

    def test_invalid_env_falls_through_with_warning(self):
        err = io.StringIO()
        with tempfile.TemporaryDirectory() as tmp, redirect_stderr(err):
            hierarchy, source = todo.resolve_hierarchy(
                Path(tmp), None, env={"TODO_HIERARCHY": "nope"}, gh_lookup=lambda root: "issues",
            )
        self.assertEqual((hierarchy, source), (("issues",), "repo-variable"))
        self.assertIn("ignoring $TODO_HIERARCHY", err.getvalue())


class MetadataAndRankingTest(unittest.TestCase):
    def test_parse_body_metadata_case_insensitive(self):
        meta = todo.parse_body_metadata(
            "Some text\nOrder: 3\npriority: HIGH\n- Backlog: true\nBlocked: yes\nOrder: not-a-number\n"
        )
        self.assertEqual(meta["order"], 3)
        self.assertEqual(meta["priority"], "high")
        self.assertTrue(meta["backlog"])
        self.assertTrue(meta["blocked"])

    def test_parse_body_metadata_ignores_garbage(self):
        meta = todo.parse_body_metadata("Order: soon\nPriority: urgent\nBacklog: maybe\n")
        self.assertIsNone(meta["order"])
        self.assertIsNone(meta["priority"])
        self.assertFalse(meta["backlog"])
        self.assertFalse(meta["blocked"])

    def test_label_priority_fallback_and_metadata_precedence(self):
        item = todo.item_from_gh("issue", make_issue(1, labels=["priority/high"], body="Priority: low"))
        self.assertEqual(item.priority, "low")  # body metadata wins over label
        item = todo.item_from_gh("issue", make_issue(2, labels=["priority/high"]))
        self.assertEqual(item.priority, "high")  # label fallback
        item = todo.item_from_gh("issue", make_issue(3, labels=["enhancement"]))
        self.assertIsNone(item.priority)

    def test_classification_buckets(self):
        cases = [
            (todo.item_from_gh("pr", make_pr(1)), "prs"),
            (todo.item_from_gh("issue", make_issue(2)), "issues"),
            (todo.item_from_gh("issue", make_issue(3, labels=["backlog"])), "backlog"),
            (todo.item_from_gh("issue", make_issue(4, body="Backlog: true")), "backlog"),
            (todo.item_from_gh("issue", make_issue(5, labels=["priority/low"])), "backlog"),
            (todo.item_from_gh("issue", make_issue(6, labels=["priority/low", "triaged"])), "issues"),
            (todo.item_from_gh("issue", make_issue(7, labels=["priority/low", "in-progress"])), "issues"),
        ]
        for item, expected in cases:
            self.assertEqual(todo.classify(item), expected, item)

    def test_ranking_order_priority_draft_blocked_tiebreak(self):
        items = [
            todo.item_from_gh("issue", make_issue(10, body="Order: 5")),
            todo.item_from_gh("issue", make_issue(11, body="Priority: critical")),
            todo.item_from_gh("issue", make_issue(12, body="Priority: low")),
            todo.item_from_gh("issue", make_issue(13)),
            todo.item_from_gh("issue", make_issue(14, body="Order: 1")),
            todo.item_from_gh("pr", make_pr(20, draft=True)),
            todo.item_from_gh("pr", make_pr(21)),
            todo.item_from_gh("pr", make_pr(22, labels=["blocked"])),
            todo.item_from_gh("issue", make_issue(9)),
            todo.item_from_gh("issue", make_issue(3)),
        ]
        for item in items:
            item.bucket = todo.classify(item)
        ranked = todo.rank_items(items, ("prs", "issues", "backlog"))
        refs = [f"{it.kind}:{it.number}" for it in ranked]
        # prs bucket first: non-draft #21, blocked #22, draft #20
        self.assertEqual(refs[:3], ["pr:21", "pr:22", "pr:20"])
        # issues bucket: Order 1 (#14), Order 5 (#10), critical (#11), low (#12), then tie-break by number (#3, #9, #13)
        self.assertEqual(refs[3:], ["issue:14", "issue:10", "issue:11", "issue:12", "issue:3", "issue:9", "issue:13"])

    def test_custom_hierarchy_reorders_buckets(self):
        items = [
            todo.item_from_gh("pr", make_pr(1)),
            todo.item_from_gh("issue", make_issue(2)),
        ]
        for item in items:
            item.bucket = todo.classify(item)
        ranked = todo.rank_items(items, ("issues", "prs"))
        self.assertEqual([it.number for it in ranked], [2, 1])


class BuildReportTest(unittest.TestCase):
    def test_env_custom_ordering_and_live_cache_write(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            prs = [make_pr(1, title="fix gate")]
            issues = [make_issue(2, title="triage this")]
            with patch.object(todo, "capture_cmd", fake_capture(prs=prs, issues=issues)):
                payload = todo.build_report(root, env={"TODO_HIERARCHY": "issues,prs"})
            self.assertEqual(payload["source"], "live")
            self.assertEqual(payload["policy"]["raw"], "issues,prs")
            self.assertEqual(payload["policy"]["source"], "env")
            self.assertEqual([it["ref"] for it in payload["items"]], ["#2", "#1"])
            self.assertEqual(payload["items"][0]["bucket"], "issues")
            self.assertEqual(payload["items"][1]["bucket"], "prs")
            cache = json.loads((root / todo.CACHE_FILE).read_text(encoding="utf-8"))
            self.assertEqual(cache["prs"], prs)
            self.assertEqual(cache["issues"], issues)
            self.assertIn("cachedAt", cache)

    def test_repo_variable_ordering_reported_and_persisted(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with patch.object(todo, "capture_cmd",
                              fake_capture(prs=[make_pr(1)], issues=[make_issue(2)], variable="issues,prs,backlog")):
                payload = todo.build_report(root, env={})
            self.assertEqual(payload["policy"]["source"], "repo-variable")
            self.assertEqual(payload["policy"]["hierarchy"], ["issues", "prs", "backlog"])
            self.assertEqual([it["ref"] for it in payload["items"]], ["#2", "#1"])
            cache = json.loads((root / todo.CACHE_FILE).read_text(encoding="utf-8"))
            self.assertEqual(cache["hierarchyVariable"], "issues,prs,backlog")

    def test_gh_down_with_cache_falls_back_to_cache(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_cache(root, prs=[make_pr(7, title="cached pr")], issues=[make_issue(8)],
                        cached_at="2026-02-02T03:04:05+00:00")
            with patch.object(todo, "capture_cmd", fake_capture(gh_ok=False)):
                payload = todo.build_report(root, env={})
            self.assertEqual(payload["source"], "cache")
            self.assertEqual(payload["cachedAt"], "2026-02-02T03:04:05+00:00")
            self.assertEqual([it["ref"] for it in payload["items"]], ["#7", "#8"])
            self.assertIn("localGit", payload)

    def test_gh_down_without_cache_is_local_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with patch.object(todo, "capture_cmd", fake_capture(gh_ok=False)):
                payload = todo.build_report(root, env={})
            self.assertEqual(payload["source"], "local-only")
            self.assertEqual(payload["items"], [])
            self.assertIsNone(payload["cachedAt"])
            self.assertIn("branch", payload["localGit"])

    def test_offline_flag_never_calls_gh_and_uses_cache(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_cache(root, issues=[make_issue(5, title="cached issue")])
            with patch.object(todo, "capture_cmd", fake_capture()), \
                    patch.object(todo, "fetch_github_items",
                                 side_effect=AssertionError("gh must not be called with --offline")):
                payload = todo.build_report(root, offline=True, env={})
            self.assertEqual(payload["source"], "cache")
            self.assertEqual([it["ref"] for it in payload["items"]], ["#5"])

    def test_offline_without_cache_is_local_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with patch.object(todo, "capture_cmd", fake_capture(gh_ok=False)):
                payload = todo.build_report(root, offline=True, env={})
            self.assertEqual(payload["source"], "local-only")
            self.assertEqual(payload["items"], [])

    def test_local_git_state_collected_in_real_repo(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            env = {**os.environ, "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t",
                   "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t"}
            subprocess.run(["git", "init", "-q"], cwd=tmp, check=True, env=env)
            subprocess.run(["git", "commit", "-q", "--allow-empty", "-m", "init"], cwd=tmp, check=True, env=env)
            with patch.object(todo, "capture_cmd", fake_capture(gh_ok=False)):
                payload = todo.build_report(root, env={})
            git_state = payload["localGit"]
            self.assertTrue(git_state["branch"])
            self.assertTrue(git_state["head"])
            self.assertFalse(git_state["dirty"])
            self.assertEqual(len(git_state["worktrees"]), 1)
            self.assertIn(git_state["branch"], git_state["localBranches"])


class FormatTest(unittest.TestCase):
    def _payload(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            prs = [make_pr(1, title="fix merge gate", labels=["priority/high"])]
            issues = [make_issue(2, title="triage backlog item", body="Order: 1\nPriority: critical", labels=["backlog"])]
            with patch.object(todo, "capture_cmd", fake_capture(prs=prs, issues=issues)):
                return todo.build_report(root, env={})

    def test_json_format_is_valid_machine_readable_structure(self):
        payload = self._payload()
        parsed = json.loads(todo.render_json(payload))
        for key in ("schemaVersion", "generatedAt", "source", "cachedAt", "policy", "localGit", "items"):
            self.assertIn(key, parsed)
        self.assertEqual(parsed["schemaVersion"], 1)
        self.assertEqual(parsed["policy"]["raw"], "prs,issues,backlog")
        self.assertEqual(parsed["policy"]["source"], "default")
        self.assertEqual([it["ref"] for it in parsed["items"]], ["#1", "#2"])
        item = parsed["items"][0]
        for key in ("rank", "bucket", "kind", "ref", "number", "title", "url", "priority", "order", "draft", "blocked", "labels"):
            self.assertIn(key, item)
        self.assertEqual(item["priority"], "high")

    def test_table_format_has_metadata_header_and_rows(self):
        text = todo.render_table(self._payload())
        self.assertIn("Policy: prs,issues,backlog (source: default)", text)
        self.assertIn("Source: live", text)
        self.assertIn("Git: branch", text)
        self.assertIn("Rank", text)
        self.assertIn("Bucket", text)
        self.assertIn("#1", text)
        self.assertIn("fix merge gate", text)
        self.assertIn("high", text)

    def test_markdown_format(self):
        text = todo.render_markdown(self._payload())
        self.assertIn("# FoodSavr todo", text)
        self.assertIn("- Policy: `prs,issues,backlog` (source: `default`)", text)
        self.assertIn("| Rank | Bucket | Ref | Priority | Order | Flags | Title |", text)
        self.assertIn("[#1](https://example.test/pull/1)", text)
        self.assertIn("triage backlog item", text)

    def test_table_local_only_explains_missing_github_data(self):
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(todo, "capture_cmd", fake_capture(gh_ok=False)):
                payload = todo.build_report(Path(tmp), env={})
        text = todo.render_table(payload)
        self.assertIn("Source: local-only", text)
        self.assertIn("local git state only", text)


class CliWiringTest(unittest.TestCase):
    def test_todo_is_registered_top_level_command(self):
        self.assertIn("todo", foodsavr.registered_command_paths())
        self.assertIn(("todo", ), [(name,) for name, _ in foodsavr.TOP_LEVEL_COMMANDS])

    def test_todo_help_documents_hierarchy_configuration(self):
        proc = subprocess.run(
            [str(ROOT / "foodsavr"), "todo", "--help"],
            cwd=ROOT, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=30,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        out = proc.stdout
        for needle in (
            "TODO_HIERARCHY",
            "prs,issues,backlog",
            "Priority: critical|high|medium|low",
            "Order: <integer>",
            "--format",
            "table",
            "json",
            "markdown",
            "--offline",
            todo.CACHE_FILE,
            "gh variable get TODO_HIERARCHY",
            "backlog",
        ):
            self.assertIn(needle, out)

    def test_todo_invalid_hierarchy_exits_2(self):
        err = io.StringIO()
        with tempfile.TemporaryDirectory() as tmp, \
                patch.object(foodsavr, "resolve_root", return_value=Path(tmp)), \
                patch.object(todo, "capture_cmd", fake_capture(gh_ok=False)), \
                redirect_stderr(err):
            code = foodsavr.main(["todo", "--hierarchy", "bogus,prs"])
        self.assertEqual(code, 2)
        self.assertIn("unknown bucket", err.getvalue())

    def test_todo_offline_json_end_to_end_exits_0_with_cache(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_cache(root, prs=[make_pr(3, title="cached")], issues=[make_issue(4)])
            buf = io.StringIO()
            with patch.object(foodsavr, "resolve_root", return_value=root), \
                    patch.object(todo, "capture_cmd", fake_capture(gh_ok=False)), \
                    patch.dict(os.environ, {}, clear=False), \
                    redirect_stdout(buf):
                os.environ.pop("TODO_HIERARCHY", None)
                code = foodsavr.main(["todo", "--offline", "--format", "json"])
            self.assertEqual(code, 0)
            parsed = json.loads(buf.getvalue())
            self.assertEqual(parsed["source"], "cache")
            self.assertEqual([it["ref"] for it in parsed["items"]], ["#3", "#4"])

    def test_todo_offline_without_cache_exits_0_local_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            buf = io.StringIO()
            with patch.object(foodsavr, "resolve_root", return_value=Path(tmp)), \
                    patch.object(todo, "capture_cmd", fake_capture(gh_ok=False)), \
                    patch.dict(os.environ, {}, clear=False), \
                    redirect_stdout(buf):
                os.environ.pop("TODO_HIERARCHY", None)
                code = foodsavr.main(["todo", "--offline", "--format", "json"])
            self.assertEqual(code, 0)
            parsed = json.loads(buf.getvalue())
            self.assertEqual(parsed["source"], "local-only")
            self.assertEqual(parsed["items"], [])

    def test_todo_table_format_via_cli(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_cache(root, issues=[make_issue(9, title="from cache")])
            buf = io.StringIO()
            with patch.object(foodsavr, "resolve_root", return_value=root), \
                    patch.object(todo, "capture_cmd", fake_capture(gh_ok=False)), \
                    redirect_stdout(buf):
                code = foodsavr.main(["todo", "--offline", "--format", "table"])
            self.assertEqual(code, 0)
            self.assertIn("from cache", buf.getvalue())
            self.assertIn("Rank", buf.getvalue())


if __name__ == "__main__":
    unittest.main()
