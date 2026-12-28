"""Locate the bounded audit buffer files (ADR 0015) and guard against event-file reintroduction."""

from __future__ import annotations

from pathlib import Path
EVENTS_REL = Path(".agents/events")  # deleted (ADR 0015); counted only by the buffer cap check
LEGACY_LEDGER_REL = Path(".agents/ledger.jsonl")
LEGACY_SESSIONS_REL = Path(".agents/sessions/index.jsonl")


def event_files(directory: Path) -> list[Path]:
    """Event files in chronological order (names start with a sortable UTC timestamp)."""
    if not directory.is_dir():
        return []
    return sorted((p for p in directory.rglob("*.jsonl") if p.is_file() and not p.name.startswith(".")),
                  key=lambda p: p.name)


def is_event_path(path: Path) -> bool:
    return path.parts[:2] == EVENTS_REL.parts
