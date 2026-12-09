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


def drain(repo: str, *, timeout: int = DRAIN_TIMEOUT_SECONDS, poll: int = POLL_SECONDS) -> list[int]:
    """Cancel active runs and wait until two consecutive snapshots show none."""
    deadline = time.monotonic() + timeout
    cancelled: list[int] = []
    cancelled_set: set[int] = set()
    empty_snapshots = 0
    while time.monotonic() < deadline:
        runs = active_runs(repo)
        if not runs:
            empty_snapshots += 1
            if empty_snapshots == 2:
                return cancelled
            time.sleep(min(poll, max(deadline - time.monotonic(), 0)))
            continue
        empty_snapshots = 0
        for run in runs:
            run_id = int(run["databaseId"])
            if run_id in cancelled_set:
                continue
            result = subprocess.run(
                ["gh", "run", "cancel", str(run_id), "--repo", repo],
                capture_output=True,
                text=True,
            )
            if result.returncode:
                # A run may finish between listing it and cancelling. Treat that as
                # success only after a fresh snapshot confirms it has stopped.
                if any(item.get("databaseId") == run_id for item in active_runs(repo)):
                    raise RuntimeError(result.stderr.strip() or f"could not cancel gate run {run_id}")
            cancelled_set.add(run_id)
            cancelled.append(run_id)
        time.sleep(min(poll, max(deadline - time.monotonic(), 0)))
    remaining = ", ".join(str(run["databaseId"]) for run in active_runs(repo)) or "unknown"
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
