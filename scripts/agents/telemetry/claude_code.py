"""Normalize Claude Code sessions and their separate subagent transcripts."""
from __future__ import annotations

from collections import deque
from datetime import datetime
from pathlib import Path

from . import (ROOT, Record, Redactor, redactor_for, add_usage, array, finalize, identifier, jsonl, make_record,
               metadata, obj, observed_metadata, operation, path_matches, time, usage_fields)

TOKENS = {
    "input_tokens": "input_tokens", "output_tokens": "output_tokens",
    "cache_creation_input_tokens": "cache_write_tokens",
    "cache_read_input_tokens": "cached_input_tokens",
}
TOOLS = {
    "Bash": "command_exec", "PowerShell": "command_exec",
    "Read": "context_load", "Glob": "context_load", "Grep": "context_load",
    "WebFetch": "context_load", "WebSearch": "context_load", "Skill": "context_load",
    "Write": "file_edit", "Edit": "file_edit", "MultiEdit": "file_edit", "NotebookEdit": "file_edit",
    "Agent": "subagent_delegation", "Task": "subagent_delegation", "AskUserQuestion": "human_wait",
}


def read_session(path: Path, root: Path, since: datetime | None, *,
                 redactor: Redactor, parent_id: str | None = None) -> tuple[Record, str | None]:
    matched = parent_id is not None
    session_id = path.stem
    observations: Record = {}
    labels: dict[str, set[str]] = {}
    messages: dict[str | int, Record] = {}
    tools: dict[str, str] = {}
    tool_summary: set[str] = set()
    timestamps = []
    queued = deque()
    for index, row in enumerate(jsonl(path)):
        if path_matches(row.get("cwd"), root):
            matched = True
        if not parent_id and (native_id := identifier(row.get("sessionId"))):
            session_id = native_id
        timestamp = time(row.get("timestamp"))
        if timestamp:
            timestamps.append(timestamp)
        kind = row.get("type")
        if kind == "assistant":
            message = obj(row.get("message"))
            observed_metadata(observations, labels, model=message.get("model"),
                     effort=row.get("perTurnEffort") or row.get("effort") or message.get("effort"))
            key = identifier(message.get("id")) or index
            # Streamed content blocks reuse a message ID and cumulative usage counters.
            messages.setdefault(key, {}).update(usage_fields(obj(message.get("usage")), TOKENS))
            for block in map(obj, array(message.get("content"))):
                if block.get("type") == "tool_use" and (name := identifier(block.get("name"))):
                    tool_id = identifier(block.get("id")) or f"{index}:{len(tools)}"
                    tools[tool_id] = name
        elif kind == "tools-used":
            names = row.get("tools")
            for name in array(names):
                if name := identifier(name):
                    tool_summary.add(name)
        elif kind == "queue-operation" and timestamp:
            if row.get("operation") == "enqueue":
                queued.append(timestamp)
            elif row.get("operation") == "dequeue" and queued:
                operation(observations, "queue_wait", queued.popleft(), timestamp)
    if not matched or not timestamps:
        return {}, None
    native_id = f"{parent_id}/{path.stem}" if parent_id else session_id
    record = make_record("claude-code", native_id)
    if not record:
        return {}, None
    record.update(observations)
    metadata(record, thread_id=native_id, parent_thread_id=parent_id, provider="anthropic")
    for counters in messages.values():
        operation(record, "model_inference")
        add_usage(record, counters)
    for name in [*tools.values(), *sorted(tool_summary.difference(tools.values()))]:
        operation(record, TOOLS.get(name, "other"))
    for _ in queued:
        operation(record, "queue_wait")
    # Keep the parent lookup even when only a child has activity after the cutoff.
    return finalize(record, timestamps, since, redactor=redactor, started=min(timestamps)), native_id


def extract(*, root: Path = ROOT, home: Path | None = None,
            since: datetime | None = None) -> list[Record]:
    projects = (home or Path.home()) / ".claude/projects"
    redactor = redactor_for(root)
    records = []
    for path in sorted(projects.glob("*/*.jsonl")):
        record, parent = read_session(path, root, since, redactor=redactor)
        if record:
            records.append(record)
        if parent:
            for child in sorted((path.parent / path.stem / "subagents").glob("*.jsonl")):
                record, _ = read_session(child, root, since, redactor=redactor, parent_id=parent)
                if record:
                    records.append(record)
    return records
