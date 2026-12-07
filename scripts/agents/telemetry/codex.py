"""Normalize Codex rollout JSONL without exporting transcript content."""
from __future__ import annotations

from datetime import datetime
from pathlib import Path

from . import (ROOT, Record, Redactor, redactor_for, add_usage, commit, finalize, jsonl, make_record, metadata,
               number, obj, observed_metadata, operation, path_matches, time, usage_fields)

TOKENS = {
    "input_tokens": "input_tokens",
    "cached_input_tokens": "cached_input_tokens",
    "cache_write_input_tokens": "cache_write_tokens",
    "output_tokens": "output_tokens",
    "reasoning_output_tokens": "reasoning_tokens",
    "total_tokens": "total_tokens",
}
ITEM_OPERATIONS = {
    "command_execution": "command_exec", "agent_message": "model_inference",
    "reasoning": "model_inference", "file_change": "file_edit", "web_search": "context_load",
    "mcp_tool_call": "context_load", "collab_agent_tool_call": "subagent_delegation",
}


WINDOW_ALIASES = {
    "primary": ("primary", "5h"),
    "secondary": ("secondary", "weekly"),
}


def _window_limit_reached(window: Record, limits: Record, slot: str) -> bool:
    if "rate_limit_reached_type" in window:
        reached = window.get("rate_limit_reached_type")
        return isinstance(reached, str) and reached.strip().lower() not in ("", "none", "unknown")
    reached = limits.get("rate_limit_reached_type")
    if not isinstance(reached, str):
        return False
    value = reached.strip().lower()
    if value in ("", "none", "unknown"):
        return False
    return value == "both" or any(alias in value for alias in WINDOW_ALIASES[slot])


def quotas(limits: Record, timestamp: datetime) -> list[Record]:
    result = []
    for slot, window_id in (("primary", "5h"), ("secondary", "weekly")):
        window = obj(limits.get(slot))
        if not window:
            continue
        limit_reached = _window_limit_reached(window, limits, slot)
        spend = window.get("spend_control_reached", limits.get("spend_control_reached")) is True
        percent = number(window.get("used_percent"), maximum=100)
        exhausted = limit_reached or spend or (percent is not None and percent >= 95)
        event = {"timestamp": timestamp.isoformat(), "provider": "codex", "window_id": window_id,
                 "event_type": "exhausted" if exhausted else "snapshot_post"}
        if exhausted:
            event["reason"] = ("spend_control_reached" if spend else
                               "rate_limit_reached" if limit_reached else "usage_threshold")
        if percent is not None:
            event["used_percent"] = percent
        minutes = window.get("window_minutes")
        if type(minutes) is int and minutes >= 0:
            event["window_duration_mins"] = minutes
        if resets := time(window.get("resets_at")):
            event["resets_at"] = resets.isoformat()
        result.append(event)
    return result


def read_session(path: Path, root: Path, since: datetime | None, redactor: Redactor) -> Record:
    record: Record = {}
    timestamps = []
    started = completed = None
    native_usage: Record = {}
    observed: dict[str, set[str]] = {}
    for row in jsonl(path):
        payload = obj(row.get("payload"))
        timestamp = time(row.get("timestamp")) or time(payload.get("timestamp"))
        kind = row.get("type")
        if kind == "session_meta":
            if not path_matches(payload.get("cwd"), root):
                return {}
            record = make_record("codex", payload.get("session_id") or payload.get("id"))
            metadata(record, parent_thread_id=payload.get("parent_thread_id"),
                     provider=payload.get("model_provider"))
            started = timestamp
            if revision := commit(obj(payload.get("git")).get("commit_hash")):
                record["references"] = {"commits": [revision]}
        if not record:
            continue
        if timestamp:
            timestamps.append(timestamp)
        if kind == "turn_context":
            observed_metadata(record, observed, model=payload.get("model"), effort=payload.get("effort"))
        elif kind == "token_usage_record":
            add_usage(record, usage_fields(obj(payload.get("usage")), TOKENS))
        elif kind == "event_msg":
            info = obj(payload.get("info"))
            native_usage = usage_fields(obj(info.get("total_token_usage")), TOKENS) or native_usage
            if timestamp and (events := quotas(obj(payload.get("rate_limits")), timestamp)):
                record.setdefault("quota_events", []).extend(events)
            event_start = time(payload.get("started_at_ms"), milliseconds=True) or time(payload.get("started_at"))
            event_end = time(payload.get("completed_at_ms"), milliseconds=True) or time(payload.get("completed_at"))
            timestamps.extend(value for value in (event_start, event_end) if value is not None)
            if event_start:
                started = min(started, event_start) if started else event_start
            if event_end:
                completed = max(completed, event_end) if completed else event_end
            item = obj(payload.get("item"))
            item_type = item.get("type")
            if isinstance(item_type, str) and item_type in ITEM_OPERATIONS and event_end:
                exit_code = item.get("exit_code")
                failed = item.get("status") == "failed" or (type(exit_code) is int and exit_code != 0)
                operation(record, ITEM_OPERATIONS[item_type], event_start, event_end, failure=failed)
    if not record:
        return {}
    if native_usage and "usage" not in record:
        record["usage"] = native_usage
    if started and completed and completed >= started:
        record.setdefault("usage", {})["wall_clock_ms"] = (completed - started).total_seconds() * 1000
    return finalize(record, timestamps, since, redactor=redactor, started=started, completed=completed)


def extract(*, root: Path = ROOT, home: Path | None = None,
            since: datetime | None = None) -> list[Record]:
    """Return one record per repository session, with an inclusive activity cutoff."""
    redactor = redactor_for(root)
    sessions = (home or Path.home()) / ".codex/sessions"
    return [record for path in sorted(sessions.rglob("*.jsonl"))
            if (record := read_session(path, root, since, redactor))]
