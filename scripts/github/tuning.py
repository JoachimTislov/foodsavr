"""Declared tuning knobs (`.agents/tuning.json`) and their exploration schedule.

A knob whose repository variable is unset or ``explore`` rotates through its arms,
one arm per ``period_days`` (UTC days since the epoch), so every consumer and the
nightly audit derive the same arm for any moment without shared state. An integer
variable pins the knob, normalized the way its consumer applies it: a non-integer
becomes ``min`` and a value outside ``min``..``max`` is clamped.
"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

REGISTRY = Path(__file__).resolve().parents[2] / ".agents" / "tuning.json"
EXPLORE = {"", "explore"}


def knobs(path: Path = REGISTRY) -> dict[str, dict]:
    return {knob["name"]: knob for knob in json.loads(path.read_text(encoding="utf-8"))["knobs"]}


def arm(knob: dict, moment: datetime) -> int:
    day = int(moment.astimezone(timezone.utc).timestamp() // 86400)
    return knob["arms"][(day // max(1, int(knob.get("period_days", 1)))) % len(knob["arms"])]


def resolve(knob: dict, raw: str | None, moment: datetime) -> tuple[int, str]:
    """Return (value, mode) where mode is ``explore`` or ``pinned``."""
    text = (raw or "").strip().lower()
    if text in EXPLORE:
        return arm(knob, moment), "explore"
    low, high = knob.get("min", 0), knob.get("max")
    try:
        value = int(text)
    except ValueError:
        value = low
    value = max(low, value if high is None else min(high, value))
    return value, "pinned"
