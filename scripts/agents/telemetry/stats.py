"""`agentctl stats`: offline analytics over the SQLite telemetry projection (#451).

Reads `telemetry_runs`, `telemetry_run_refs`, `telemetry_operations` and
`telemetry_quota_events` read-only. Each run counts once in totals, however many
references it carries. A child thread's time is not counted again inside its
parent: the parent's `subagent_delegation` time leaves the operation split and
its active compute, and only root threads add wall-clock time. A quota event
seen by two sources counts once, in exhaustion counts, waits and burn alike.
"""
from __future__ import annotations

from collections import Counter, defaultdict
from collections.abc import Iterable
from contextlib import closing
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import re
import sqlite3
from typing import Any

from . import time as parse_time
from .storage import DIFF_FIELDS, QUOTA_FIELDS, RUN_FIELDS, USAGE_FIELDS

if "." in __package__:
    from ..agentctl import STATS_FORMATS as FORMATS, STATS_GROUPS as GROUPS
else:
    from agentctl import STATS_FORMATS as FORMATS, STATS_GROUPS as GROUPS

HINT = ("Run 'agentctl telemetry collect', then 'agentctl telemetry sync' (or 'agentctl knowledge rebuild') "
        "to load telemetry into the local database.")
TOKEN_FIELDS = ("input_tokens", "cached_input_tokens", "cache_write_tokens", "output_tokens", "reasoning_tokens",
                "total_tokens", "cost_usd")
FAILED = {"failed", "error", "interrupted", "cancelled"}
NUMBER = re.compile(r"(\d+)$")
NONE, UNKNOWN = "(none)", "(unknown)"
# Window names as harness_usage reports them; exact durations win.
WINDOWS = {300: "5h", 10080: "weekly"}
# Providers whose input_tokens already include the cached reads (Codex); others report them beside it.
INCLUSIVE_INPUT = {"codex", "openai"}
WINDOW_NAMES = {"5h": "5h", "five_hour": "5h", "session": "5h", "weekly": "weekly", "7d": "weekly", "seven_day": "weekly"}


@dataclass
class Run:
    row: dict[str, Any]
    refs: dict[str, set[str]] = field(default_factory=lambda: defaultdict(set))
    operations: dict[str, list[float]] = field(default_factory=dict)
    quota: list[dict[str, Any]] = field(default_factory=list)

    def get(self, name: str) -> Any:
        return self.row.get(name)

    def amount(self, name: str) -> float:
        return self.row.get(name) or 0


# ------------------------------------------------------------------ loading

def load(database: Path, since: datetime | None = None) -> list[Run]:
    """Projected runs recorded since about `since` (select() applies the exact bound).

    A missing database or projection is no runs. Timestamps carry offsets, so the
    SQL bound is one day early and compares the date prefix only. All four tables
    are read in one short read transaction, so a concurrent sync cannot mix generations.
    """
    if not database.is_file():
        return []
    bound = (since - timedelta(days=1)).date().isoformat() if since else ""
    scoped = "record_id IN (SELECT record_id FROM telemetry_runs WHERE recorded_at >= ?)"
    columns = ", ".join(("record_id", *RUN_FIELDS, *USAGE_FIELDS, *DIFF_FIELDS))
    try:
        with closing(sqlite3.connect(f"{database.resolve().as_uri()}?mode=ro", uri=True,
                                     isolation_level=None)) as connection:
            connection.row_factory = sqlite3.Row
            connection.execute("BEGIN")  # one snapshot; closing the connection ends it
            runs = {row["record_id"]: Run(dict(row)) for row in
                    connection.execute(f"SELECT {columns} FROM telemetry_runs WHERE recorded_at >= ?", (bound,))}
            for row in connection.execute(
                    f"SELECT record_id, ref_type, ref_value FROM telemetry_run_refs WHERE {scoped}", (bound,)):
                runs[row["record_id"]].refs[row["ref_type"]].add(row["ref_value"])
            for row in connection.execute(
                    "SELECT record_id, operation, duration_ms, count, failure_count FROM telemetry_operations "
                    f"WHERE {scoped}", (bound,)):
                runs[row["record_id"]].operations[row["operation"]] = [row["duration_ms"], row["count"],
                                                                       row["failure_count"]]
            for row in connection.execute(
                    f"SELECT record_id, {', '.join(QUOTA_FIELDS)} FROM telemetry_quota_events WHERE {scoped} "
                    "ORDER BY id", (bound,)):
                runs[row["record_id"]].quota.append(dict(row))
    except sqlite3.Error:
        return []
    return [runs[key] for key in sorted(runs)]


def number(value: Any) -> str | None:
    """`#451`, `owner/repo#451`, a GitHub URL or `451` -> `451`."""
    match = NUMBER.search(str(value).strip()) if value is not None else None
    return match[1] if match else None


def label(value: str) -> str:
    return f"#{value}" if value.isdigit() else value


def numbers(run: Run, kind: str) -> set[str]:
    return {number(value) or value for value in run.refs.get(kind, ())}


def select(runs: Iterable[Run], *, since: datetime | None, pr: str | None, issue: str | None,
           batch: str | None, provider: str | None) -> list[Run]:
    selected = []
    for run in runs:
        moment = parse_time(run.get("recorded_at"))
        if since and (moment is None or moment < since):
            continue
        if any(wanted and number(wanted) not in numbers(run, kind)
               for kind, wanted in (("pr", pr), ("issue", issue), ("queue_batch", batch))):
            continue
        if provider and str(run.get("provider") or "").casefold() != provider.casefold():
            continue
        selected.append(run)
    return selected


# --------------------------------------------------------------- aggregates

def ratio(part: float, whole: float) -> float | None:
    return round(part / whole, 4) if whole else None


def tidy(value: float) -> int | float:
    return int(value) if float(value).is_integer() else round(value, 4)


def lineage(runs: list[Run]) -> tuple[set[str], set[str]]:
    """(thread ids in scope, thread ids of in-scope runs that have an in-scope child thread)."""
    threads = {run.get("thread_id") for run in runs if run.get("thread_id")}
    return threads, {run.get("parent_thread_id") for run in runs if run.get("parent_thread_id") in threads}


def delegated(run: Run, covered: set[str]) -> float:
    """Delegation time a parent spent waiting on children whose own records are in scope."""
    return run.operations.get("subagent_delegation", [0])[0] if run.get("thread_id") in covered else 0


def timing(runs: list[Run]) -> tuple[float, float]:
    """(wall clock of root threads, active compute without covered delegation)."""
    threads, covered = lineage(runs)
    wall = sum(run.amount("wall_clock_ms") for run in runs if run.get("parent_thread_id") not in threads)
    active = sum(max(0, run.amount("active_compute_ms") - delegated(run, covered)) for run in runs)
    return wall, active


def operation_totals(runs: list[Run]) -> tuple[list[dict[str, Any]], float]:
    _, covered = lineage(runs)
    totals: dict[str, list[float]] = {}
    excluded = 0.0
    for run in runs:
        for name, (duration, count, failures) in run.operations.items():
            if name == "subagent_delegation" and run.get("thread_id") in covered:
                excluded += duration  # the child thread's own operations account for this time
                duration = 0
            total = totals.setdefault(name, [0, 0, 0])
            total[0] += duration
            total[1] += count
            total[2] += failures
    whole = sum(total[0] for total in totals.values())
    rows = [{"operation": name, "duration_ms": tidy(duration), "share": ratio(duration, whole) or 0.0,
             "count": int(count), "failure_count": int(failures), "failure_rate": ratio(failures, count) or 0.0}
            for name, (duration, count, failures) in totals.items()]
    rows.sort(key=lambda row: (-row["duration_ms"], row["operation"]))
    return rows, excluded


def prompt_tokens(run: Run) -> float:
    """Prompt tokens including cache reads, whichever way the provider reports them."""
    inputs, cached = run.amount("input_tokens"), run.amount("cached_input_tokens")
    inclusive = (str(run.get("provider") or "").casefold() in INCLUSIVE_INPUT or run.get("source") == "codex")
    return inputs if inclusive and cached <= inputs else inputs + cached


def tokens(runs: list[Run]) -> list[dict[str, Any]]:
    grouped: dict[tuple[str, str], list[Run]] = defaultdict(list)
    for run in runs:
        grouped[(run.get("provider") or UNKNOWN, run.get("model") or UNKNOWN)].append(run)
    rows = []
    for (provider, model), members in sorted(grouped.items()):
        row: dict[str, Any] = {"provider": provider, "model": model, "runs": len(members)}
        row.update({name: tidy(sum(run.amount(name) for run in members)) for name in TOKEN_FIELDS})
        # Share of prompt tokens read from cache; unknown when no run reports cache reads.
        reported = any(run.get("cached_input_tokens") is not None for run in members)
        row["cache_hit_ratio"] = ratio(row["cached_input_tokens"], sum(prompt_tokens(run) for run in members)) \
            if reported else None
        rows.append(row)
    return rows


def window(event: dict[str, Any]) -> str:
    name = str(event.get("window_id") or "").casefold()
    return WINDOWS.get(event.get("window_duration_mins")) or WINDOW_NAMES.get(name) or name or UNKNOWN


def unique_events(runs: list[Run]) -> list[tuple[Run, dict[str, Any]]]:
    seen, events = set(), []
    for run in runs:
        for event in run.quota:
            key = (event["timestamp"], event["event_type"], event["provider"], window(event),
                   event.get("fallback_provider"))
            if key not in seen:
                seen.add(key)
                events.append((run, event))
    return events


def burn(events: list[dict[str, Any]]) -> float | None:
    """5h window burn of one run's events: explicit attribution, else the post-run snapshot deltas."""
    for kind in ("burn_attribution", "snapshot_post"):
        deltas = [event["delta_percent"] for event in events
                  if event["event_type"] == kind and event.get("delta_percent") is not None and window(event) == "5h"]
        if deltas:
            return sum(deltas)
    return None


def top(counter: Counter[str], limit: int = 5) -> list[dict[str, Any]]:
    ranked = sorted(counter.items(), key=lambda item: (-item[1], item[0]))[:limit]
    return [{"key": key, "percent": tidy(value)} for key, value in ranked]


def quota_impact(runs: list[Run]) -> dict[str, Any]:
    events = unique_events(runs)
    exhausted = Counter((event["provider"], window(event)) for _, event in events if event["event_type"] == "exhausted")
    rerouted = [run.get("record_id") for run, event in events if event["event_type"] == "rerouted"]
    owned: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for run, event in events:
        owned[run.get("record_id")].append(event)
    wait = 0.0
    for run in runs:
        waits = [event.get("wait_ms") or 0 for event in owned[run.get("record_id")] if event["event_type"] == "wait"]
        # The quota_wait timer stands in for the run's wait events, unless another run already counted them all.
        counted = any(event["event_type"] == "wait" for event in run.quota) and not waits
        wait += max(0 if counted else run.operations.get("quota_wait", [0])[0], sum(waits))
    burns = {key: value for key, own in owned.items() if (value := burn(own)) is not None}
    by_work, by_operation = Counter(), Counter()
    for run in runs:
        if not (value := burns.get(run.get("record_id"))):
            continue
        by_work[run.get("work_type") or UNKNOWN] += value
        spent = sum(duration for duration, _, _ in run.operations.values())
        for name, (duration, _, _) in run.operations.items():
            if spent and duration:
                by_operation[name] += value * duration / spent
    return {
        "exhausted": [{"provider": provider, "window": name, "count": count}
                      for (provider, name), count in sorted(exhausted.items())],
        "quota_wait_ms": tidy(wait),
        "rerouted": len(rerouted),
        "rerouted_runs": len(set(rerouted)),
        "rerouted_share": ratio(len(set(rerouted)), len(runs)) or 0.0,
        "avg_5h_burn_percent": tidy(sum(burns.values()) / len(burns)) if burns else None,
        "top_5h_burn": {"operations": top(by_operation), "work_types": top(by_work)},
    }


def changed(runs: list[Run]) -> dict[str, int | float]:
    """Diff totals; runs that report the same commits describe one change, measured if any run measured it."""
    measured = lambda run: any(run.get(name) is not None for name in DIFF_FIELDS)
    diffs: dict[Any, Run] = {}
    for run in runs:
        key = frozenset(run.refs.get("commit", ())) or run.get("record_id")
        if key not in diffs or (measured(run) and not measured(diffs[key])):
            diffs[key] = run
    return {name: tidy(sum(run.amount(name) for run in diffs.values())) for name in DIFF_FIELDS}


def overview(runs: list[Run]) -> dict[str, Any]:
    attempts = [run for run in runs if run.get("attempt_count") is not None]
    errors = [run for run in runs if run.amount("error_count") > 0 or str(run.get("status") or "").casefold() in FAILED]
    count = lambda name: dict(sorted(Counter(run.get(name) for run in runs if run.get(name)).items()))
    references = lambda kind: [label(value) for value in sorted({v for run in runs for v in numbers(run, kind)},
                                                                key=lambda v: (not v.isdigit(), int(v) if v.isdigit() else 0, v))]
    return {
        "runs": len(runs),
        "sessions": len({run.get("session_id") for run in runs}),
        "prs": references("pr"),
        "issues": references("issue"),
        "work_types": count("work_type"),
        "review_tiers": count("review_tier"),
        **changed(runs),
        "retry_rate": ratio(sum(run.amount("attempt_count") > 1 for run in attempts), len(attempts)) or 0.0,
        "error_rate": ratio(len(errors), len(runs)) or 0.0,
    }


def group_keys(run: Run, group_by: str) -> list[str]:
    if group_by in ("pr", "issue"):
        return [label(value) for value in sorted(numbers(run, group_by))] or [NONE]
    if group_by == "operation":
        return sorted(run.operations)
    return [run.get(group_by) or UNKNOWN]


def groups(runs: list[Run], group_by: str) -> list[dict[str, Any]]:
    members: dict[str, list[Run]] = defaultdict(list)
    for run in runs:
        for key in group_keys(run, group_by):
            members[key].append(run)
    rows = []
    for key, group in members.items():
        operations, _ = operation_totals(group)
        exhausted = sum(1 for _, event in unique_events(group) if event["event_type"] == "exhausted")
        wall, active = timing(group)
        rows.append({
            "key": key, "runs": len(group), "sessions": len({run.get("session_id") for run in group}),
            "wall_clock_ms": tidy(wall), "active_compute_ms": tidy(active),
            "total_tokens": tidy(sum(run.amount("total_tokens") for run in group)),
            "cost_usd": tidy(sum(run.amount("cost_usd") for run in group)),
            "files_changed": changed(group)["files_changed"],
            "exhausted": exhausted,
            "top_operation": operations[0]["operation"] if operations else None,
        })
    rows.sort(key=lambda row: (-row["wall_clock_ms"], -row["runs"], row["key"]))
    return rows


def report(database: Path, *, since: datetime | None = None, pr: str | None = None, issue: str | None = None,
           batch: str | None = None, provider: str | None = None, group_by: str = "pr",
           now: datetime | None = None) -> dict[str, Any]:
    if group_by not in GROUPS:
        raise ValueError(f"unknown --group-by {group_by!r}: use {', '.join(GROUPS)}")
    filters = {"since": since.isoformat() if since else None, "pr": pr, "issue": issue, "batch": batch,
               "provider": provider, "group_by": group_by}
    result: dict[str, Any] = {"database": str(database), "generated_at": (now or datetime.now(timezone.utc)).isoformat(),
                              "filters": filters}
    runs = select(load(database, since), since=since, pr=pr, issue=issue, batch=batch, provider=provider)
    if not runs:
        return {**result, "empty": True, "hint": HINT}
    operations, excluded = operation_totals(runs)
    wall, active = timing(runs)
    return {
        **result, "empty": False,
        "overview": overview(runs),
        "compute": {
            "wall_clock_ms": tidy(wall),
            "active_compute_ms": tidy(active),
            "overlap_excluded_ms": tidy(excluded),
            "operations": operations,
            "tokens": tokens(runs),
        },
        "quota": quota_impact(runs),
        "groups": groups(runs, group_by),
    }


def summary(database: Path, *, now: datetime | None = None, since: datetime | None = None) -> dict[str, Any] | None:
    """Compact last-24h figures for `agentctl status`, or None without telemetry."""
    now = now or datetime.now(timezone.utc)
    since = since or now - timedelta(hours=24)
    runs = select(load(database, since), since=since, pr=None, issue=None, batch=None, provider=None)
    if not runs:
        return None
    operations, _ = operation_totals(runs)
    impact = quota_impact(runs)
    hits = Counter()
    for row in impact["exhausted"]:
        hits[row["window"]] += row["count"]
    top_operation = next(({key: row[key] for key in ("operation", "duration_ms", "share")}
                          for row in operations if row["duration_ms"]), None)
    return {"runs": len(runs), "exhausted_5h": hits["5h"], "exhausted_weekly": hits["weekly"],
            "quota_wait_ms": impact["quota_wait_ms"], "top_operation": top_operation}


# ---------------------------------------------------------------- rendering

def duration(ms: float) -> str:
    seconds = ms / 1000
    if seconds < 60:
        return f"{seconds:.1f}s"
    minutes, seconds = divmod(int(seconds), 60)
    if minutes < 60:
        return f"{minutes}m{seconds:02d}s"
    hours, minutes = divmod(minutes, 60)
    return f"{hours}h{minutes:02d}m"


def percent(value: float | None) -> str:
    return "-" if value is None else f"{value * 100:.1f}%"


def amount(value: Any) -> str:
    if value is None:
        return "-"
    if isinstance(value, float) and not value.is_integer():
        return f"{value:,.2f}"
    return f"{int(value):,}"


def mapping(values: dict[str, Any]) -> str:
    return ", ".join(f"{key} {value}" for key, value in values.items()) or "-"


Table = tuple[list[str], list[list[str]]]


def sections(result: dict[str, Any]) -> list[tuple[str, list[tuple[str, str]], list[Table]]]:
    """(title, facts, tables of (headers, rows)) for the three sections."""
    view, compute, impact = result["overview"], result["compute"], result["quota"]
    group_by = result["filters"]["group_by"]
    overview_facts = [
        ("runs", str(view["runs"])), ("sessions", str(view["sessions"])),
        ("PRs", ", ".join(view["prs"]) or "-"), ("issues", ", ".join(view["issues"]) or "-"),
        ("work types", mapping(view["work_types"])), ("review tiers", mapping(view["review_tiers"])),
        ("changed", f"{view['files_changed']} files, +{view['insertions']} -{view['deletions']}"),
        ("retry rate", percent(view["retry_rate"])), ("error rate", percent(view["error_rate"])),
    ]
    group_rows = [[row["key"], str(row["runs"]), duration(row["wall_clock_ms"]), duration(row["active_compute_ms"]),
                   amount(row["total_tokens"]), amount(row["cost_usd"]), str(row["exhausted"]),
                   row["top_operation"] or "-"] for row in result["groups"]]
    compute_facts = [("wall clock", duration(compute["wall_clock_ms"])),
                     ("active compute", duration(compute["active_compute_ms"]))]
    if compute["overlap_excluded_ms"]:
        compute_facts.append(("delegation overlap excluded", duration(compute["overlap_excluded_ms"])))
    operation_rows = [[row["operation"], duration(row["duration_ms"]), percent(row["share"]), str(row["count"]),
                       percent(row["failure_rate"])] for row in compute["operations"]]
    token_rows = [[row["provider"], row["model"], str(row["runs"]), *(amount(row[name]) for name in TOKEN_FIELDS[:5]),
                   percent(row["cache_hit_ratio"]), amount(row["cost_usd"])] for row in compute["tokens"]]
    burn_value = impact["avg_5h_burn_percent"]
    quota_facts = [
        ("limit hits", ", ".join(f"{row['provider']} {row['window']} x{row['count']}" for row in impact["exhausted"]) or "none"),
        ("quota wait", duration(impact["quota_wait_ms"])),
        ("rerouted", f"{impact['rerouted']} ({percent(impact['rerouted_share'])} of runs)"),
        ("avg 5h burn per run", "-" if burn_value is None else f"{burn_value}%"),
        ("top 5h burn (operations)", ", ".join(f"{row['key']} {row['percent']}%" for row in impact["top_5h_burn"]["operations"]) or "-"),
        ("top 5h burn (work types)", ", ".join(f"{row['key']} {row['percent']}%" for row in impact["top_5h_burn"]["work_types"]) or "-"),
    ]
    return [
        ("Overview", overview_facts,
         [([group_by, "runs", "wall", "compute", "tokens", "cost_usd", "limit hits", "top operation"], group_rows)]),
        ("Compute & operations", compute_facts, [
            (["operation", "time", "share", "count", "failure rate"], operation_rows),
            (["provider", "model", "runs", "input", "cached", "cache write", "output", "reasoning", "cache hit",
              "cost_usd"], token_rows)]),
        ("Usage-limit impact", quota_facts, []),
    ]


def text_table(headers: list[str], rows: list[list[str]]) -> list[str]:
    widths = [max(len(headers[i]), *(len(row[i]) for row in rows)) for i in range(len(headers))]
    line = lambda cells: "  ".join(cell.ljust(widths[i]) for i, cell in enumerate(cells)).rstrip()
    return [line(headers), *(line(row) for row in rows)]


def render(result: dict[str, Any], fmt: str) -> str:
    if fmt == "json":
        return json.dumps(result, indent=2, sort_keys=True)
    if fmt not in FORMATS:
        raise ValueError(f"unknown --format {fmt!r}: use {', '.join(FORMATS)}")
    if result["empty"]:
        return f"No telemetry runs match the filters. {result['hint']}"
    since = result["filters"]["since"]
    title = "Agent telemetry" + (f" since {since}" if since else "")
    lines = [f"# {title}" if fmt == "md" else title]
    for heading, facts, tables in sections(result):
        lines.append("")
        if fmt == "md":
            lines.append(f"## {heading}")
            lines.extend(f"- **{key}**: {value}" for key, value in facts)
            for headers, rows in tables:
                if rows:
                    lines.extend(["", "| " + " | ".join(headers) + " |", "|" + "---|" * len(headers)])
                    lines.extend("| " + " | ".join(row) + " |" for row in rows)
        else:
            lines.append(heading)
            width = max((len(key) for key, _ in facts), default=0)
            lines.extend(f"  {key.ljust(width)}  {value}" for key, value in facts)
            for headers, rows in tables:
                if rows:
                    lines.extend(["", *(f"  {line}" for line in text_table(headers, rows))])
    return "\n".join(lines)
