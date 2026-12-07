"""Normalize Antigravity ACP step metadata."""
from __future__ import annotations

from datetime import datetime
from pathlib import Path

from . import (ROOT, Record, Redactor, redactor_for, add_usage, finalize, jsonl, make_record, observed_metadata,
               number, operation, path_matches, time, usage_fields)

STEPS = {"PLANNER_RESPONSE": "model_inference", "RUN_COMMAND": "command_exec",
         "VIEW_FILE": "context_load"}
TOKENS = {"input_tokens": "input_tokens", "output_tokens": "output_tokens",
          "cache_read_tokens": "cached_input_tokens"}


def read_session(path: Path, root: Path, since: datetime | None, redactor: Redactor) -> Record:
    record = make_record("antigravity", path.parents[2].name)
    if not record:
        return {}
    timestamps = []
    labels: dict[str, set[str]] = {}
    for row in jsonl(path):
        cwd = row.get("cwd")
        if cwd and not path_matches(cwd, root):
            return {}
        kind = row.get("type") or row.get("step_type")
        started = time(row.get("created_at"))
        if not isinstance(kind, str) or kind not in STEPS or not started:
            continue
        completed = time(row.get("completed_at"))
        timestamps.append(started)
        if completed:
            timestamps.append(completed)
        exit_code = row.get("exit_code")
        operation(record, STEPS[kind], started, completed, failure=(
            row.get("status") in ("failed", "error", "ERROR", "FAILED")
            or (kind == "RUN_COMMAND" and type(exit_code) is int and exit_code != 0)
        ), duration=number(row.get("duration_ms")))
        if kind == "PLANNER_RESPONSE":
            add_usage(record, usage_fields(row, TOKENS))
            observed_metadata(record, labels, model=row.get("model"))
    return finalize(record, timestamps, since, redactor=redactor, started=min(timestamps, default=None))


def extract(*, root: Path = ROOT, home: Path | None = None,
            since: datetime | None = None) -> list[Record]:
    """Read ACP transcripts, including older CLI installs with the same layout.

    ACP logs without workspace metadata are scoped to the supplied home.
    """
    redactor = redactor_for(root)
    base = home or Path.home()
    installs = (base / ".gemini/antigravity-acp", base / "antigravity-acp",
                base / ".gemini/antigravity-cli")
    records = {}
    for install in installs:
        for path in sorted(install.glob("brain/*/.system_generated/logs/transcript.jsonl")):
            if (record := read_session(path, root, since, redactor)):
                records.setdefault(record["session_id"], record)
    return list(records.values())
