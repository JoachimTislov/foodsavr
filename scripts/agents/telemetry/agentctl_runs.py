"""Normalize repository-local agentctl workflow result and event metadata."""
from __future__ import annotations

from datetime import datetime
from pathlib import Path
import re

from . import (OPERATION_TYPES, QUOTA_EVENT_TYPES, ROOT, WORKFLOW_USAGE_ALIASES,
               Record, Redactor, array, commit, decode, finalize, identifier, jsonl,
               make_record, metadata, number, obj, redactor_for, time, usage_fields)

REF = re.compile(r"(?:https://github\.com/[\w.-]+/[\w.-]+/(?:issues|pull)/|"
                 r"(?:[\w.-]+/[\w.-]+)?#)?[0-9]+", re.ASCII)


def operation_row(row: Record) -> Record:
    op = row.get("operation")
    if not isinstance(op, str) or op not in OPERATION_TYPES:
        return {}
    duration = number(row.get("duration_ms"))
    count, failures = row.get("count"), row.get("failure_count")
    if duration is None or type(count) is not int or type(failures) is not int or not 0 <= failures <= count:
        return {}
    return {"operation": op, "duration_ms": duration,
            "count": count, "failure_count": failures}


def timed_event(event: Record) -> Record:
    """Translate S2 attempt and acceptance events when no result summary exists."""
    kind = event.get("type")
    if kind == "attempt.completed":
        operation, failed = "model_inference", bool(event.get("failure_kind"))
    elif kind == "acceptance.completed":
        operation, failed = "acceptance_check", event.get("passed") is False
    else:
        return {}
    failed = failed or event.get("status") in ("failed", "unavailable", "cancelled")
    return operation_row({"operation": operation, "duration_ms": event.get("duration_ms"),
                          "count": 1, "failure_count": int(failed)})


def quota_row(row: Record) -> Record:
    timestamp, provider = time(row.get("timestamp")), identifier(row.get("provider"))
    event_type = row.get("event_type")
    if not timestamp or not provider or not isinstance(event_type, str) or event_type not in QUOTA_EVENT_TYPES:
        return {}
    result = {"timestamp": timestamp.isoformat(), "provider": provider, "event_type": event_type}
    metadata(result, window_id=row.get("window_id"), fallback_provider=row.get("fallback_provider"),
             fallback_model=row.get("fallback_model"))
    # Reason codes are single words, with no paths, assignments or event prose.
    reason = row.get("reason")
    if isinstance(reason, str) and re.fullmatch(r"[a-z][a-z0-9_-]{0,63}", reason):
        result["reason"] = reason
    if resets := time(row.get("resets_at")):
        result["resets_at"] = resets.isoformat()
    minutes = row.get("window_duration_mins")
    if type(minutes) is int and minutes >= 0:
        result["window_duration_mins"] = minutes
    for key, minimum, maximum in (("used_percent", 0, 100), ("delta_percent", -100, 100),
                                  ("wait_ms", 0, float("inf"))):
        if (value := number(row.get(key), minimum, maximum)) is not None:
            result[key] = value
    return result


def references(data: Record) -> Record:
    refs: Record = {}
    for field in ("issues", "prs"):
        if entries := [v for v in array(data.get(field)) if isinstance(v, str) and REF.fullmatch(v)]:
            refs[field] = entries
    if commits := [v for value in array(data.get("commits")) if (v := commit(value))]:
        refs["commits"] = commits
    batch = data.get("queue_batch")
    if isinstance(batch, str) and REF.fullmatch(batch):
        refs["queue_batch"] = batch
    return refs


def read_run(path: Path, since: datetime | None, redactor: Redactor) -> Record:
    try:
        data = decode(path.read_bytes())
    except OSError:
        return {}
    run_id = identifier(data.get("run_id"))
    if not run_id:
        return {}
    record = make_record("agentctl", run_id)
    record["run_id"] = run_id
    metadata(record, provider=data.get("provider"), model=data.get("model"), status=data.get("status"),
             effort=data.get("effort"), work_type=data.get("work_type"), review_tier=data.get("review_tier"))
    if refs := references(obj(data.get("references"))):
        record["references"] = refs
    counters = {name: name for name in (*WORKFLOW_USAGE_ALIASES, "wall_clock_ms", "active_compute_ms",
                                        "attempt_count", "compaction_count", "error_count", "context_peak_ratio")}
    usage = usage_fields(obj(data.get("usage")), counters)
    for key in ("wall_clock_ms", "active_compute_ms"):
        if (elapsed := number(data.get(key))) is not None:
            usage[key] = elapsed
    if usage:
        record["usage"] = usage
    started, completed = time(data.get("started_at")), time(data.get("completed_at"))
    timestamps = []
    event_operations, event_quotas = [], []
    for event in jsonl(path.with_name("events.jsonl")):
        timestamp = time(event.get("timestamp"))
        if timestamp:
            timestamps.append(timestamp)
            if event.get("type") == "run.started":
                started = started or timestamp
            if event.get("type") in ("run.completed", "run.cancelled"):
                completed = completed or timestamp
        operation = operation_row(obj(event.get("operation")) or event) or timed_event(event)
        if operation:
            event_operations.append(operation)
        quota_data = {**event, **obj(event.get("quota_event"))}
        event_type = event.get("type")
        if isinstance(event_type, str) and event_type.startswith("quota."):
            quota_data.setdefault("event_type", event_type.removeprefix("quota."))
        quota = quota_row(quota_data)
        if quota:
            event_quotas.append(quota)
    for key, project, fallback in (("operations", operation_row, event_operations),
                                   ("quota_events", quota_row, event_quotas)):
        rows = [value for row in array(data.get(key)) if (value := project(obj(row)))]
        if rows or fallback:
            record[key] = rows or fallback
    timestamps.extend(t for row in record.get("quota_events", []) if (t := time(row["timestamp"])))
    return finalize(record, timestamps, since, redactor=redactor, started=started, completed=completed)


def extract(*, root: Path = ROOT, home: Path | None = None,
            since: datetime | None = None) -> list[Record]:
    redactor = redactor_for(root)
    runs = root / ".agents/state/runs"
    return [record for path in sorted(runs.glob("*/result.json"))
            if (record := read_run(path, since, redactor))]
