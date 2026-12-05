"""Read frozen repository event records (#665)."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any

EVENTS_REL = Path(".agents/events")
LEGACY_LEDGER_REL = Path(".agents/ledger.jsonl")
LEGACY_SESSIONS_REL = Path(".agents/sessions/index.jsonl")


def event_files(directory: Path) -> list[Path]:
    """Event files in chronological order (names start with a sortable UTC timestamp)."""
    if not directory.is_dir():
        return []
    return sorted((p for p in directory.rglob("*.jsonl") if p.is_file() and not p.name.startswith(".")),
                  key=lambda p: p.name)


def read_events(directory: Path, stream: str | None = None) -> list[dict[str, Any]]:
    """Records of the event files, oldest first; unreadable files are skipped."""
    rows = []
    for path in event_files(directory):
        try:
            value = json.loads(path.read_text(encoding="utf-8").splitlines()[0])
        except (OSError, ValueError, IndexError):
            continue
        if isinstance(value, dict) and (stream is None or value.get("stream") == stream):
            rows.append(value)
    return rows


def directory_digest(directory: Path) -> str:
    """Cheap fingerprint of an events directory: file names and sizes (event files are immutable)."""
    files = event_files(directory)
    digest = hashlib.sha256()
    for path in files:
        digest.update(f"{path.relative_to(directory).as_posix()}:{path.stat().st_size}\n".encode())
    return digest.hexdigest() if files else ""


def is_event_path(path: Path) -> bool:
    return path.parts[:2] == EVENTS_REL.parts
