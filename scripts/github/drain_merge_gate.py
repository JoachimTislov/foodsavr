#!/usr/bin/env python3
"""Cancel and drain active merge-gate runs after AUTO_REVIEW is switched off."""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
from typing import Any

ACTIVE_STATUSES = frozenset({"queued", "in_progress", "waiting", "requested", "pending"})
POLL_SECONDS = 5
DRAIN_TIMEOUT_SECONDS = 21 * 60


def gh(*args: str) -> str:
    result = subprocess.run(["gh", *args], capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or f"gh {' '.join(args)} failed")
    return result.stdout


def active_runs(repo: str) -> list[dict[str, Any]]:
    raw = gh("run", "list", "--repo", repo, "--workflow", "merge-gate.yml", "--limit", "1000",
             "--json", "databaseId,status")
    runs = json.loads(raw)
    if not isinstance(runs, list):
        raise RuntimeError("gh run list returned an invalid response")
    return [run for run in runs if run.get("status") in ACTIVE_STATUSES]


def cancel_active_runs(repo: str, runs: list[dict[str, Any]], cancelled: set[int]) -> dict[int, str]:
    """Request cancellation once per run; GitHub has no bulk-cancel endpoint."""
    errors: dict[int, str] = {}
    for run in runs:
        run_id = int(run["databaseId"])
        if run_id in cancelled:
            continue
        result = subprocess.run(
            ["gh", "run", "cancel", str(run_id), "--repo", repo],
            capture_output=True,
            text=True,
        )
        if result.returncode:
            errors[run_id] = result.stderr.strip() or f"could not cancel gate run {run_id}"
        else:
            cancelled.add(run_id)
    return errors


def drain(repo: str, *, timeout: int = DRAIN_TIMEOUT_SECONDS, poll: int = POLL_SECONDS) -> list[int]:
    """Cancel active runs and wait until two consecutive snapshots show none."""
    deadline = time.monotonic() + timeout
    cancelled: set[int] = set()
    cancellation_errors: dict[int, str] = {}
    empty_snapshots = 0
    runs: list[dict[str, Any]] = []
    while time.monotonic() < deadline:
        runs = active_runs(repo)
        if not runs:
            empty_snapshots += 1
            if empty_snapshots == 2:
                return sorted(cancelled)
            cancellation_errors.clear()
        else:
            empty_snapshots = 0
            still_active = {int(run["databaseId"]) for run in runs}
            for run_id in still_active & cancellation_errors.keys():
                raise RuntimeError(cancellation_errors[run_id])
            cancellation_errors = cancel_active_runs(repo, runs, cancelled)
        time.sleep(min(poll, max(deadline - time.monotonic(), 0)))
    remaining = ", ".join(str(run["databaseId"]) for run in runs) or "unknown"
    raise RuntimeError(f"timed out waiting for active merge-gate runs to stop: {remaining}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", required=True, help="GitHub repository in OWNER/REPO form")
    args = parser.parse_args(argv)
    try:
        cancelled = drain(args.repo)
    except (RuntimeError, json.JSONDecodeError, KeyError, TypeError, ValueError) as error:
        print(f"merge-gate pause not confirmed: {error}", file=sys.stderr)
        return 1
    if cancelled:
        print(f"merge-gate paused; cancelled and drained {len(cancelled)} active run(s)")
    else:
        print("merge-gate paused; no active runs")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
