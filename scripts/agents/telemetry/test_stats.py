"""`agentctl stats` aggregation over the SQLite telemetry projection, at the stats module boundary."""
from datetime import datetime, timezone
import json
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory
import unittest
from unittest import mock

from . import ROOT, stats, storage

NOW = datetime(2026, 12, 8, 12, 0, tzinfo=timezone.utc)


def run(native, *, at="2026-12-08T10:00:00+00:00", source="agentctl", operations=(), quota=(), refs=None,
        usage=None, diff=None, **fields):
    record = {"record_id": f"{source}:{native}", "schema_version": 1, "source": source, "harness": source,
              "session_id": f"{source}:{native}", "recorded_at": at, "started_at": at}
    record.update(fields)
    if operations:
        record["operations"] = [{"operation": name, "duration_ms": ms, "count": count, "failure_count": failed}
                                for name, ms, count, failed in operations]
    if quota:
        record["quota_events"] = list(quota)
    if refs:
        record["references"] = refs
    if usage:
        record["usage"] = usage
    if diff:
        record["diff_summary"] = diff
    return record


def quota(event_type, provider="claude", *, at="2026-12-08T09:00:00+00:00", **fields):
    return {"timestamp": at, "event_type": event_type, "provider": provider, **fields}


class StatsTest(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.database = Path(directory.name) / "knowledge.sqlite3"

    def project(self, *records):
        connection = sqlite3.connect(self.database)
        connection.executescript((ROOT / ".agents/knowledge/schema.sql").read_text(encoding="utf-8"))
        with connection:
            storage.project(connection, records)
        connection.close()

    def report(self, **filters):
        return stats.report(self.database, now=NOW, **{"since": None, **filters})


class Interleaved:
    """A connection that runs `write` just before the first query whose SQL starts with `before`."""

    def __init__(self, connection, before, write):
        self.connection, self.before, self.write = connection, before, write

    def execute(self, sql, *args):
        if self.write and sql.startswith(self.before):
            self.write, write = None, self.write
            write()
        return self.connection.execute(sql, *args)

    def __getattr__(self, name):
        return getattr(self.connection, name)

    def __setattr__(self, name, value):
        if name in ("connection", "before", "write"):
            object.__setattr__(self, name, value)
        else:
            setattr(self.connection, name, value)


class LoadTests(StatsTest):
    def test_reads_one_snapshot_while_a_sync_commits(self):
        self.project(run("a", refs={"prs": ["#1"]}))
        writer = sqlite3.connect(self.database)
        self.addCleanup(writer.close)
        writer.execute("PRAGMA journal_mode=WAL")

        def sync():
            with writer:
                storage.project(writer, [run("b", refs={"prs": ["#2"]})])

        connect = sqlite3.connect
        opened = lambda *args, **kwargs: Interleaved(connect(*args, **kwargs), "SELECT record_id, ref_type", sync)
        with mock.patch.object(stats.sqlite3, "connect", opened):
            runs = stats.load(self.database)

        # Every table is read from the snapshot taken before the sync committed.
        self.assertEqual([(r.get("record_id"), dict(r.refs)) for r in runs], [("agentctl:a", {"pr": {"#1"}})])


class OverviewTests(StatsTest):
    def test_counts_each_run_once_across_its_references(self):
        self.project(
            run("a", work_type="implement", review_tier="balanced", refs={"prs": ["owner/repo#10", "#11"],
                "issues": ["#451"], "commits": ["abcdef1"]}, diff={"files_changed": 3, "insertions": 10, "deletions": 2},
                usage={"attempt_count": 2, "error_count": 1}),
            run("b", work_type="review", review_tier="fast", refs={"prs": ["https://github.com/o/r/pull/10"],
                "commits": ["abcdef1"]}, diff={"files_changed": 3, "insertions": 10, "deletions": 2},
                usage={"attempt_count": 1}, status="failed"),
            run("c", work_type="implement", usage={"attempt_count": 1}),
        )
        overview = self.report(group_by="pr")["overview"]

        self.assertEqual(overview["runs"], 3)
        self.assertEqual(overview["sessions"], 3)
        self.assertEqual(overview["prs"], ["#10", "#11"])
        self.assertEqual(overview["issues"], ["#451"])
        self.assertEqual(overview["work_types"], {"implement": 2, "review": 1})
        self.assertEqual(overview["review_tiers"], {"balanced": 1, "fast": 1})
        # Two runs reporting the same commits describe one change.
        self.assertEqual((overview["files_changed"], overview["insertions"], overview["deletions"]), (3, 10, 2))
        self.assertAlmostEqual(overview["retry_rate"], 1 / 3, places=4)
        self.assertAlmostEqual(overview["error_rate"], 2 / 3, places=4)

    def test_shared_commits_keep_the_measured_diff(self):
        self.project(
            run("a", refs={"commits": ["abcdef1"]}),
            run("b", source="codex", refs={"commits": ["abcdef1"]},
                diff={"files_changed": 3, "insertions": 10, "deletions": 2}),
            run("c", source="t3-code", refs={"commits": ["abcdef1"]},
                diff={"files_changed": 3, "insertions": 10, "deletions": 2}),
        )
        overview = self.report()["overview"]
        # The unmeasured record sorts first; the change is still counted once with its measurements.
        self.assertEqual((overview["files_changed"], overview["insertions"], overview["deletions"]), (3, 10, 2))

    def test_groups_by_pr_keep_runs_without_references(self):
        self.project(run("a", refs={"prs": ["#10", "#11"]}, usage={"total_tokens": 100}),
                     run("b", refs={"prs": ["#10"]}, usage={"total_tokens": 50}), run("c"))
        groups = {group["key"]: group for group in self.report(group_by="pr")["groups"]}

        self.assertEqual({key: group["runs"] for key, group in groups.items()}, {"#10": 2, "#11": 1, "(none)": 1})
        self.assertEqual(groups["#10"]["total_tokens"], 150)


class ComputeTests(StatsTest):
    def test_operation_shares_failure_rates_and_order(self):
        self.project(
            run("a", operations=[("ci_validation", 6000, 2, 1), ("model_inference", 3000, 3, 0)],
                usage={"wall_clock_ms": 10000, "active_compute_ms": 9000}),
            run("b", operations=[("model_inference", 1000, 1, 1)], usage={"wall_clock_ms": 2000, "active_compute_ms": 1000}),
        )
        compute = self.report()["compute"]

        self.assertEqual((compute["wall_clock_ms"], compute["active_compute_ms"]), (12000, 10000))
        self.assertEqual([(o["operation"], o["duration_ms"], o["count"], o["failure_count"]) for o in compute["operations"]],
                         [("ci_validation", 6000, 2, 1), ("model_inference", 4000, 4, 1)])
        self.assertEqual([o["share"] for o in compute["operations"]], [0.6, 0.4])
        self.assertEqual([o["failure_rate"] for o in compute["operations"]], [0.5, 0.25])

    def test_child_threads_are_not_counted_twice_inside_their_parent(self):
        self.project(
            run("parent", source="t3-code", thread_id="parent", usage={"wall_clock_ms": 10000, "active_compute_ms": 10000},
                operations=[("subagent_delegation", 8000, 1, 0), ("model_inference", 2000, 1, 0)]),
            run("child", source="t3-code", thread_id="child", parent_thread_id="parent",
                usage={"wall_clock_ms": 8000, "active_compute_ms": 7000}, operations=[("command_exec", 7000, 1, 0)]),
        )
        compute = self.report()["compute"]

        self.assertEqual(compute["wall_clock_ms"], 10000)
        # The parent's 8000 ms waiting on the child is the child's 7000 ms of compute.
        self.assertEqual(compute["active_compute_ms"], 9000)
        self.assertEqual(compute["overlap_excluded_ms"], 8000)
        by_name = {o["operation"]: o for o in compute["operations"]}
        self.assertEqual(by_name["subagent_delegation"]["duration_ms"], 0)
        self.assertEqual(by_name["subagent_delegation"]["count"], 1)
        self.assertEqual(sum(o["duration_ms"] for o in compute["operations"]), 9000)

    def test_groups_do_not_count_a_child_inside_its_parent_either(self):
        self.project(
            run("parent", source="t3-code", thread_id="parent", refs={"prs": ["#7"]}, usage={"wall_clock_ms": 10000},
                operations=[("subagent_delegation", 8000, 1, 0)]),
            run("child", source="t3-code", thread_id="child", parent_thread_id="parent", refs={"prs": ["#7"]},
                usage={"wall_clock_ms": 8000}),
        )
        group = self.report(group_by="pr")["groups"][0]
        self.assertEqual((group["key"], group["runs"], group["wall_clock_ms"]), ("#7", 2, 10000))

    def test_a_child_without_its_parent_in_scope_counts_in_full(self):
        self.project(run("child", source="t3-code", thread_id="child", parent_thread_id="gone",
                         usage={"wall_clock_ms": 8000}))
        self.assertEqual(self.report()["compute"]["wall_clock_ms"], 8000)

    def test_tokens_by_provider_and_model(self):
        self.project(
            run("a", provider="anthropic", model="opus", usage={
                "input_tokens": 100, "cached_input_tokens": 300, "cache_write_tokens": 50, "output_tokens": 20,
                "reasoning_tokens": 5, "total_tokens": 120, "cost_usd": 0.25}),
            run("b", provider="anthropic", model="opus", usage={"input_tokens": 100, "output_tokens": 10, "cost_usd": 0.5}),
            run("c", provider="openai", model="gpt", usage={"input_tokens": 10}),
        )
        tokens = {(row["provider"], row["model"]): row for row in self.report()["compute"]["tokens"]}

        opus = tokens[("anthropic", "opus")]
        self.assertEqual((opus["runs"], opus["input_tokens"], opus["cached_input_tokens"], opus["output_tokens"],
                          opus["reasoning_tokens"], opus["cache_write_tokens"]), (2, 200, 300, 30, 5, 50))
        self.assertEqual(opus["cost_usd"], 0.75)
        self.assertEqual(opus["cache_hit_ratio"], 0.6)
        self.assertIsNone(tokens[("openai", "gpt")]["cache_hit_ratio"])


    def test_cache_hit_ratio_for_inclusive_and_separate_input(self):
        self.project(
            # Codex reports cached tokens inside input_tokens; Claude Code reports them beside it.
            run("a", source="codex", provider="openai", model="gpt",
                usage={"input_tokens": 100, "cached_input_tokens": 80}),
            run("b", source="t3-code", provider="codex", model="gpt",
                usage={"input_tokens": 100, "cached_input_tokens": 60}),
            run("c", provider="anthropic", model="opus", usage={"input_tokens": 20, "cached_input_tokens": 80}),
        )
        ratios = {(row["provider"], row["model"]): row["cache_hit_ratio"] for row in self.report()["compute"]["tokens"]}
        self.assertEqual(ratios, {("openai", "gpt"): 0.8, ("codex", "gpt"): 0.6, ("anthropic", "opus"): 0.8})


class QuotaTests(StatsTest):
    def test_exhaustion_waits_reroutes_and_burn(self):
        shared = quota("exhausted", "codex", window_id="5h", window_duration_mins=300)
        self.project(
            run("a", work_type="implement", operations=[("model_inference", 3000, 1, 0), ("quota_wait", 1000, 1, 0)],
                quota=[shared, quota("exhausted", "codex", at="2026-12-08T09:30:00+00:00", window_id="7d",
                                     window_duration_mins=10080),
                       quota("wait", "codex", wait_ms=400),
                       quota("rerouted", "codex", fallback_provider="claude"),
                       quota("snapshot_post", window_id="5h", window_duration_mins=300, used_percent=45, delta_percent=4),
                       quota("snapshot_post", window_id="7d", window_duration_mins=10080, used_percent=12, delta_percent=1)]),
            # The same exhaustion seen by a second source is one hit.
            run("b", source="codex", work_type="review", operations=[("ci_validation", 1000, 1, 0)],
                quota=[shared, quota("wait", "claude", wait_ms=2500),
                       quota("burn_attribution", window_id="5h", window_duration_mins=300, delta_percent=2)]),
            run("c", work_type="review"),
        )
        impact = self.report()["quota"]

        self.assertEqual(impact["exhausted"], [{"provider": "codex", "window": "5h", "count": 1},
                                               {"provider": "codex", "window": "weekly", "count": 1}])
        # Per run, the larger of the quota_wait operation and the wait events counts.
        self.assertEqual(impact["quota_wait_ms"], 3500)
        self.assertEqual((impact["rerouted"], impact["rerouted_runs"]), (1, 1))
        self.assertAlmostEqual(impact["rerouted_share"], 1 / 3, places=4)
        self.assertEqual(impact["avg_5h_burn_percent"], 3)
        self.assertEqual(impact["top_5h_burn"]["work_types"], [{"key": "implement", "percent": 4},
                                                               {"key": "review", "percent": 2}])
        self.assertEqual(impact["top_5h_burn"]["operations"], [{"key": "model_inference", "percent": 3},
                                                               {"key": "ci_validation", "percent": 2},
                                                               {"key": "quota_wait", "percent": 1}])

    def test_windows_by_duration_and_attribution_before_snapshots(self):
        self.project(
            run("a", refs={"prs": ["#1"]}, quota=[
                quota("exhausted", window_duration_mins=300),
                quota("exhausted", at="2026-12-08T09:01:00+00:00", window_duration_mins=10080),
                quota("exhausted", at="2026-12-08T09:02:00+00:00", window_duration_mins=60),
                quota("snapshot_post", window_duration_mins=300, delta_percent=9),
                quota("burn_attribution", window_duration_mins=300, delta_percent=3)]),
            run("b", refs={"prs": ["#2"]}),
        )
        result = self.report(group_by="pr")
        self.assertEqual([(row["window"], row["count"]) for row in result["quota"]["exhausted"]],
                         [("(unknown)", 1), ("5h", 1), ("weekly", 1)])
        # An explicit attribution replaces the run's snapshot delta instead of adding to it.
        self.assertEqual(result["quota"]["avg_5h_burn_percent"], 3)
        self.assertEqual({row["key"]: row["exhausted"] for row in result["groups"]}, {"#1": 3, "#2": 0})

    def test_windows_without_ids_stay_distinct_and_one_window_counts_once(self):
        self.project(
            run("a", quota=[quota("exhausted", window_duration_mins=300),
                            quota("exhausted", window_duration_mins=10080)]),
            # The same 5h window seen with an id instead of a duration is the same hit.
            run("b", source="codex", quota=[quota("exhausted", window_id="5h")]),
        )
        self.assertEqual([(row["window"], row["count"]) for row in self.report()["quota"]["exhausted"]],
                         [("5h", 1), ("weekly", 1)])

    def test_a_wait_and_burn_seen_by_two_sources_count_once(self):
        events = [quota("wait", wait_ms=1000),
                  quota("snapshot_post", window_id="5h", window_duration_mins=300, delta_percent=4)]
        self.project(
            run("a", work_type="implement", operations=[("model_inference", 1000, 1, 0)], quota=events),
            run("b", source="codex", work_type="implement", operations=[("model_inference", 1000, 1, 0),
                                                                        ("quota_wait", 1000, 1, 0)], quota=events),
        )
        impact = self.report()["quota"]
        self.assertEqual(impact["quota_wait_ms"], 1000)
        self.assertEqual(impact["avg_5h_burn_percent"], 4)
        self.assertEqual(impact["top_5h_burn"]["work_types"], [{"key": "implement", "percent": 4}])
        self.assertEqual(stats.summary(self.database, now=NOW)["quota_wait_ms"], 1000)

    def test_no_quota_data_reports_zero_and_unknown_burn(self):
        self.project(run("a"))
        impact = self.report()["quota"]
        self.assertEqual((impact["exhausted"], impact["quota_wait_ms"], impact["rerouted"]), ([], 0, 0))
        self.assertIsNone(impact["avg_5h_burn_percent"])


class FilterTests(StatsTest):
    def setUp(self):
        super().setUp()
        self.project(
            run("old", at="2026-11-01T00:00:00+00:00", provider="openai", refs={"prs": ["#1"]}),
            run("pr", at="2026-12-08T11:00:00+01:00", provider="anthropic", refs={"prs": ["owner/repo#451"]}),
            run("issue", provider="Anthropic", refs={"issues": ["#742"], "queue_batch": "746"}),
        )

    def runs(self, **filters):
        result = self.report(**filters)
        return 0 if result["empty"] else result["overview"]["runs"]

    def test_filters(self):
        self.assertEqual(self.runs(), 3)
        self.assertEqual(self.runs(since=storage.parse_since("7d", NOW)), 2)
        self.assertEqual(self.runs(pr="451"), 1)
        self.assertEqual(self.runs(pr="#451"), 1)
        self.assertEqual(self.runs(issue="742"), 1)
        self.assertEqual(self.runs(batch="#746"), 1)
        self.assertEqual(self.runs(provider="anthropic"), 2)
        self.assertEqual(self.runs(provider="anthropic", pr="1"), 0)

    def test_since_compares_instants_not_strings(self):
        # 11:00+01:00 is 10:00Z: inside a 09:30Z bound, outside a 10:30Z bound, though it sorts after both as text.
        self.assertEqual(self.runs(since=datetime(2026, 12, 8, 9, 30, tzinfo=timezone.utc)), 2)
        self.assertEqual(self.runs(since=datetime(2026, 12, 8, 10, 30, tzinfo=timezone.utc)), 0)

    def test_group_by_operation_provider_and_work_type(self):
        self.project(run("a", provider="openai", work_type="implement", operations=[("ci_validation", 10, 1, 0)]),
                     run("b", provider="openai", operations=[("ci_validation", 5, 1, 0), ("file_edit", 1, 1, 0)]))
        keys = lambda group_by: {g["key"]: g["runs"] for g in self.report(group_by=group_by)["groups"]}
        self.assertEqual(keys("operation"), {"ci_validation": 2, "file_edit": 1})
        self.assertEqual(keys("provider"), {"openai": 2})
        self.assertEqual(keys("work_type"), {"implement": 1, "(unknown)": 1})
        with self.assertRaises(ValueError):
            self.report(group_by="colour")


class EmptyTests(StatsTest):
    def test_missing_database_is_empty_with_hint(self):
        result = self.report()
        self.assertTrue(result["empty"])
        self.assertIn("agentctl telemetry collect", result["hint"])
        self.assertIn("agentctl telemetry sync", result["hint"])
        self.assertFalse(self.database.exists())

    def test_database_without_telemetry_tables_is_empty(self):
        sqlite3.connect(self.database).close()
        self.assertTrue(self.report()["empty"])

    def test_filters_that_match_nothing_are_empty(self):
        self.project(run("a"))
        self.assertTrue(self.report(pr="9")["empty"])
        self.assertIsNone(stats.summary(self.database, now=NOW, since=NOW))

    def test_empty_renders_hint_in_every_format(self):
        result = self.report()
        for fmt in stats.FORMATS:
            with self.subTest(fmt):
                text = stats.render(result, fmt)
                if fmt == "json":
                    self.assertEqual(json.loads(text)["empty"], True)
                self.assertIn("agentctl telemetry sync", text)


class RenderTests(StatsTest):
    def setUp(self):
        super().setUp()
        self.project(run("a", provider="anthropic", model="opus", work_type="implement", refs={"prs": ["#10"]},
                         operations=[("ci_validation", 90000, 1, 0)], usage={"wall_clock_ms": 120000, "input_tokens": 5},
                         quota=[quota("exhausted", window_id="5h", window_duration_mins=300)]))

    def test_table_and_markdown_name_the_three_sections(self):
        result = self.report()
        for fmt, marker in (("table", ""), ("md", "## ")):
            with self.subTest(fmt):
                text = stats.render(result, fmt)
                for title in ("Overview", "Compute & operations", "Usage-limit impact"):
                    self.assertIn(marker + title, text)
                self.assertIn("ci_validation", text)
                self.assertIn("#10", text)
        self.assertIn("| operation |", stats.render(result, "md"))

    def test_json_is_the_report(self):
        result = self.report()
        self.assertEqual(json.loads(stats.render(result, "json")), json.loads(json.dumps(result)))


class SummaryTests(StatsTest):
    def test_summary_names_runs_limit_hits_and_top_operation(self):
        self.project(
            run("a", operations=[("ci_validation", 3000, 1, 0), ("model_inference", 1000, 1, 0)],
                quota=[quota("exhausted", window_id="5h", window_duration_mins=300),
                       quota("exhausted", at="2026-12-08T09:10:00+00:00", window_id="7d", window_duration_mins=10080)]),
            run("b", at="2026-12-01T00:00:00+00:00", operations=[("file_edit", 99999, 1, 0)]),
        )
        summary = stats.summary(self.database, now=NOW)

        self.assertEqual(summary, {"runs": 1, "exhausted_5h": 1, "exhausted_weekly": 1, "quota_wait_ms": 0,
                                   "top_operation": {"operation": "ci_validation", "duration_ms": 3000, "share": 0.75}})

    def test_summary_is_none_without_telemetry(self):
        self.assertIsNone(stats.summary(self.database, now=NOW))


if __name__ == "__main__":
    unittest.main()
