"""Read the T3 Code v2 projection tables through a read-only SQLite snapshot."""
from __future__ import annotations

from collections import defaultdict
from contextlib import closing
from datetime import datetime
from pathlib import Path
import re
import sqlite3

from . import (ROOT, Record, Redactor, redactor_for, add_usage, decode, finalize, identifier, make_record, metadata,
               number, obj, observed_metadata, operation, path_matches, time, usage_fields)
from .git_diff import git, repository_slug

PREFIX = "orchestration_v2_projection_"
ITEMS = {
    "command_execution": "command_exec", "reasoning": "model_inference",
    "assistant_message": "model_inference", "file_change": "file_edit",
    "file_search": "context_load", "web_search": "context_load", "dynamic_tool": "context_load",
    "subagent": "subagent_delegation", "compaction": "compaction_handoff",
    "handoff": "compaction_handoff", "user_input_request": "human_wait", "secret_request": "human_wait",
}
TOKENS = {
    "inputTokens": "input_tokens", "outputTokens": "output_tokens",
    "cachedInputTokens": "cached_input_tokens", "cacheCreationTokens": "cache_write_tokens",
    "reasoningOutputTokens": "reasoning_tokens", "reasoningTokens": "reasoning_tokens",
}
VERIFY = re.compile(r"\b(?:tests?|unittest|pytest|lint|ruff|check(?:s|_\w+)?|analyze|typecheck)\b", re.I)
FAILURES = ("failed", "error", "interrupted", "cancelled")


def rows(db: sqlite3.Connection, table: str, columns: str, thread_id: str | None = None,
         *, order: str = "") -> sqlite3.Cursor:
    query = f"SELECT {columns} FROM {table}"
    if thread_id is not None:
        query += " WHERE thread_id = ?"
    if order:
        query += f" ORDER BY {order}"
    return db.execute(query, (thread_id,) if thread_id is not None else ())


def linked_prs(db: sqlite3.Connection, slug: str | None) -> dict[str, set[int]]:
    linked = defaultdict(set)
    if slug:
        for thread, repository, pr in rows(db, "projection_thread_pull_requests",
                                           "thread_id, repository, number"):
            if isinstance(repository, str) and repository.casefold() == slug and type(pr) is int and pr > 0:
                linked[thread].add(pr)
    return linked


def read_thread(db: sqlite3.Connection, thread: sqlite3.Row, since: datetime | None, *,
                redactor: Redactor, parent: str | None, delegated: list[tuple[str, str | None]], prs: list[str]) -> Record:
    thread_id = thread["thread_id"]
    record = make_record("t3-code", thread_id)
    if not record:
        return {}
    metadata(record, thread_id=thread_id, parent_thread_id=parent, provider=thread["default_provider"])
    if prs:
        record["references"] = {"prs": prs}
    started = time(thread["created_at"])
    updated = time(thread["updated_at"])
    timestamps = [updated] if updated else []
    completed = None
    labels: dict[str, set[str]] = {}
    for run in rows(db, PREFIX + "runs", "provider, status, requested_at, completed_at, payload_json",
                    thread_id, order="requested_at, run_id"):
        payload = decode(run["payload_json"])
        requested = time(run["requested_at"]) or time(payload.get("requestedAt"))
        run_start, work_start = time(payload.get("startedAt")), time(payload.get("workStartedAt"))
        run_end = time(run["completed_at"]) or time(payload.get("completedAt"))
        timestamps.extend(t for t in (requested, run_start, work_start, run_end) if t is not None)
        completed = run_end
        metadata(record, status=run["status"])
        observed_metadata(record, labels, provider=run["provider"],
                          model=obj(payload.get("modelSelection")).get("model"))
        if requested and (queue_end := run_start or work_start):
            operation(record, "queue_wait", requested, queue_end)
        if run_start and work_start:
            operation(record, "workspace_prep", run_start, work_start)
    attempts = {row["attempt_id"]: row["run_id"] for row in
                rows(db, PREFIX + "run_attempts", "attempt_id, run_id", thread_id)}
    if attempts:
        add_usage(record, {"attempt_count": len(attempts)})
    timestamps.extend(read_turns(db, thread_id, record, attempts, delegated, labels))
    for kind, status, updated_at, data in rows(
        db, PREFIX + "turn_items", "type, status, updated_at, payload_json", thread_id,
        order="updated_at, turn_item_id",
    ):
        if not isinstance(kind, str) or kind not in ITEMS:
            continue
        payload = decode(data)
        operation_type = ITEMS[kind]
        if kind == "command_execution" and any(
            isinstance(value, str) and VERIFY.search(value)
            for value in (payload.get("title"), payload.get("command"), payload.get("input"))
        ):
            operation_type = "local_verify"
        begin = time(payload.get("startedAt"))
        end = time(payload.get("completedAt"))
        if end is None and (status in ("completed", "succeeded", *FAILURES) or type(payload.get("exitCode")) is int):
            end = time(updated_at)
        timestamps.extend(t for t in (begin, end) if t is not None)
        code = payload.get("exitCode")
        operation(record, operation_type, begin, end, failure=(
            status in FAILURES or payload.get("status") in FAILURES or (type(code) is int and code != 0)
        ))
    return finalize(record, timestamps, since, redactor=redactor, started=started, completed=completed)


def read_turns(db: sqlite3.Connection, thread_id: str, record: Record,
               attempts: dict[str, str], delegated: list[tuple[str, str | None]],
               labels: dict[str, set[str]]) -> list[datetime]:
    delegated_runs = {run for run, _ in delegated}
    delegated_provider_threads = {native for _, native in delegated if native}
    peak = None
    timestamps = []
    for provider_thread, attempt, started, completed, data in rows(
        db, PREFIX + "provider_turns", "provider_thread_id, run_attempt_id, started_at, completed_at, payload_json",
        thread_id, order="started_at, provider_turn_id",
    ):
        if provider_thread in delegated_provider_threads:
            continue
        payload = decode(data)
        timestamps.extend(t for value in (started or payload.get("startedAt"),
                                           completed or payload.get("completedAt"))
                          if (t := time(value)))
        context = obj(payload.get("tokenUsage"))
        turn = obj(payload.get("turnTokenUsage"))
        used, maximum = number(context.get("usedTokens")), number(context.get("maxTokens"))
        if maximum and used is not None:
            peak = max(peak or 0, min(used, maximum) / maximum)
        observed_metadata(record, labels, model=payload.get("model"))
        # Ambiguous aggregates can contain the linked child's counters. Keep explicitly
        # main-agent counters, and fall back to tokenUsage only when turnTokenUsage is absent.
        usage_source = turn if turn else context
        if usage_source.get("usageScope") != "main_agent" and (
            attempts.get(attempt) in delegated_runs
            or turn.get("hasSubagents") is True
            or context.get("hasSubagents") is True
            or (attempt not in attempts and delegated_runs)
        ):
            continue
        add_usage(record, usage_fields(usage_source, TOKENS))
    if peak is not None:
        record.setdefault("usage", {})["context_peak_ratio"] = peak
    return timestamps


def read_database(db: sqlite3.Connection, root: Path, since: datetime | None) -> list[Record]:
    redactor = redactor_for(root)
    slug = repository_slug(root)
    links = linked_prs(db, slug)
    common = git(root, "rev-parse", "--path-format=absolute", "--git-common-dir").decode(errors="replace").strip()
    roots = [root]
    if common and Path(common).name == ".git":
        roots.append(Path(common).parent)
    projects = {project for project, workspace in rows(db, "projection_projects", "project_id, workspace_root")
                if any(path_matches(workspace, candidate) for candidate in roots)}
    threads = {}
    selected = set()
    for thread in rows(db, PREFIX + "threads",
                       "thread_id, project_id, default_provider, created_at, updated_at, deleted_at, payload_json"):
        thread_id = identifier(thread["thread_id"])
        if not thread_id or thread["deleted_at"]:
            continue
        threads[thread_id] = thread
        workspace = decode(thread["payload_json"]).get("worktreePath")
        if (thread["project_id"] in projects or thread_id in links
                or any(path_matches(workspace, candidate) for candidate in roots)):
            selected.add(thread_id)

    children = defaultdict(list)
    parents = {}
    for parent, run, provider_thread, child in rows(
        db, PREFIX + "subagents", "thread_id, run_id, provider_thread_id, child_thread_id",
        order="thread_id, run_id, child_thread_id",
    ):
        if parent in threads and child in threads and child != parent:
            children[parent].append((run, provider_thread, child))
            parents.setdefault(child, parent)
    frontier = list(selected)
    while frontier:
        for _, _, child in children[frontier.pop()]:
            if child not in selected:
                selected.add(child)
                frontier.append(child)

    records = []
    for thread_id in sorted(selected):
        delegated = [(run, provider_thread) for run, provider_thread, _ in children[thread_id]]
        prs = [f"{slug}#{pr}" for pr in sorted(links.get(thread_id, ()))]
        record = read_thread(db, threads[thread_id], since, redactor=redactor, parent=parents.get(thread_id),
                             delegated=delegated, prs=prs)
        if record:
            records.append(record)
    return records


def extract(*, root: Path = ROOT, home: Path | None = None,
            since: datetime | None = None, t3_db: Path | None = None) -> list[Record]:
    """Return one record per matched thread. Incompatible or absent stores yield []."""
    path = t3_db or (home or Path.home()) / ".t3/userdata/statev2.sqlite"
    try:
        with closing(sqlite3.connect(f"{path.resolve().as_uri()}?mode=ro", uri=True, timeout=3)) as db:
            db.row_factory = sqlite3.Row
            db.execute("BEGIN")
            return read_database(db, root, since)
    except (OSError, sqlite3.Error):
        return []
