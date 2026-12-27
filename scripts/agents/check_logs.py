#!/usr/bin/env python3
"""Assert the JSONL format of active repository-maintained logs."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import event_log as el  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]

# ADR 0015: the ledger and session index form a bounded audit buffer of at most
# 50 records in total (aim for the tens, not the cap); per-event files are deleted.
BUFFER_CAP = 50


def buffer_count(root: Path) -> tuple[int, str]:
    """Total records held by the audit buffer, with a per-part breakdown."""
    parts: list[str] = []
    total = 0
    for rel in (el.LEGACY_LEDGER_REL, el.LEGACY_SESSIONS_REL):
        path = root / rel
        if path.is_file():
            count = sum(1 for line in path.read_text(encoding="utf-8").splitlines() if line.strip())
            total += count
            parts.append(f"{rel.as_posix()}: {count}")
    events = root / el.EVENTS_REL
    if events.is_dir():
        count = len(el.event_files(events))
        total += count
        parts.append(f"{el.EVENTS_REL.as_posix()}: {count}")
    return total, "; ".join(parts) or "empty"


def check_buffer(root: Path) -> list[str]:
    total, parts = buffer_count(root)
    if total > BUFFER_CAP:
        return [f"agent audit buffer exceeds {BUFFER_CAP} records ({total}: {parts}); prune it to the cap (ADR 0015)"]
    return []


def reject_constant(value: str) -> None:
    raise ValueError(f"non-JSON number: {value}")


def validate(path: Path) -> None:
    """Require UTF-8, newline-terminated JSON objects, and no blank records."""
    content = path.read_text(encoding="utf-8")
    if content and not content.endswith("\n"):
        raise ValueError(f"{path}: missing final newline")
    for number, line in enumerate(content.splitlines(), 1):
        try:
            record = json.loads(line, parse_constant=reject_constant)
            if not isinstance(record, dict):
                raise ValueError("record must be an object")
        except ValueError as error:
            raise ValueError(f"{path}:{number}: {error}") from error


def check(root: Path, paths: list[str]) -> list[str]:
    errors = []
    for name in filter(None, paths):
        path = Path(name)
        if el.is_event_path(path) or path in {el.LEGACY_LEDGER_REL, el.LEGACY_SESSIONS_REL}:
            continue
        is_log = (
            path.parts[0] in {"log", "logs"}
            or path.suffix == ".log"
            or path.stem.endswith("ledger")
            or (path.parent == Path(".agents/sessions") and path.stem == "index")
            or (path.parent == Path(".agents/reviews") and path.stem == "history")
        )
        if is_log and path.suffix != ".jsonl":
            errors.append(f"{name}: repository logs must use .jsonl")
        elif path.suffix == ".jsonl":
            try:
                validate(root / path)
            except (ValueError, OSError) as error:
                errors.append(str(error))
                continue
    return errors


def main() -> int:
    paths = subprocess.check_output(
        ["git", "ls-files", "-z"], cwd=ROOT,
    ).decode().rstrip("\0").split("\0")
    errors = check(ROOT, paths) + check_buffer(ROOT)
    for error in errors:
        print(error)
    if not errors:
        print("Repository logs: JSONL OK")
    return int(bool(errors))


if __name__ == "__main__":
    raise SystemExit(main())
