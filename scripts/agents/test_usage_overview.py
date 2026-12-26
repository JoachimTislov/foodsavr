#!/usr/bin/env python3
"""Unit tests for unified harness + API/CI usage and cost overview (#1137)."""

from __future__ import annotations

import json
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

AGENTS_DIR = Path(__file__).resolve().parent
ROOT = AGENTS_DIR.parents[1]
if str(AGENTS_DIR) not in sys.path:
    sys.path.insert(0, str(AGENTS_DIR))

import usage_overview as uo  # noqa: E402


def _write_json(path: Path, payload: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload), encoding="utf-8")


def _write_jsonl(path: Path, rows: list[dict[str, object]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(row) + "\n" for row in rows), encoding="utf-8")


class UsageOverviewTests(unittest.TestCase):
    def test_empty_and_missing_dirs_report_no_data_gracefully(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            report = uo.collect_usage_overview(
                root=root,
                state_dir=root / "missing-state",
                database=root / "missing.sqlite3",
                providers_file=ROOT / ".agents/runners/providers.json",
                home=root / "missing-home",
                t3_db=root / "missing-t3.db",
                include_transcripts=True,
                probe_quota=False,
                now=datetime(2026, 12, 26, 12, 0, tzinfo=timezone.utc),
            )
            self.assertFalse(report["has_data"])
            self.assertEqual(report["total_entries"], 0)
            self.assertEqual(report["sections"]["harness"]["entries"], 0)
            self.assertEqual(report["sections"]["api"]["entries"], 0)

            table = uo.render_usage_overview(report, fmt="table")
            self.assertIn("no data", table)
            md = uo.render_usage_overview(report, fmt="markdown")
            self.assertIn("_no data recorded", md)

    def test_aggregates_harness_api_billing_separation_and_deduplication(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            state_dir = root / "state"
            providers_path = root / "providers.json"
            _write_json(providers_path, {
                "providers": {
                    "antigravity": {
                        "billing_mode": "subscription-quota",
                        "models": {
                            "gemini-helium": {"tier": "fast"},
                        },
                    },
                    "claude": {
                        "billing_mode": "subscription-quota",
                        "models": {
                            "claude-opus-5-5": {"tier": "deep"},
                        },
                    },
                    "gemini": {
                        "billing_mode": "metered-api",
                        "models": {
                            "gemini-3.8-flash": {
                                "tier": "fast",
                                "input_usd_per_1m": 0.50,
                                "output_usd_per_1m": 2.00,
                                "cached_input_usd_per_1m": 0.10,
                            },
                            "gemini-4-neon": {"tier": "standard"},
                        },
                    },
                    "codex": {
                        "billing_mode": "subscription-quota",
                        "models": {"gpt-6.2-sol": {"tier": "code-specialist"}},
                    },
                },
            })

            # 1. Executed agentctl run with orchestrator + worker steps
            _write_json(state_dir / "runs/run-exec/result.json", {
                "run_id": "run-exec",
                "status": "succeeded",
                "completed_at": "2026-12-26T10:00:00+00:00",
                "steps": [
                    {
                        "id": "dispatch",
                        "role": "orchestrator",
                        "work_type": "orchestration",
                        "provider": "antigravity",
                        "selected_model": "gemini-helium",
                        "usage": {"input_tokens": 1000, "output_tokens": 200},
                    },
                    {
                        "id": "implement",
                        "role": "implementer",
                        "work_type": "implementation",
                        "provider": "claude",
                        "selected_model": "claude-opus-5-5",
                        "usage": {"input_tokens": 5000, "cached_input_tokens": 1000, "output_tokens": 1500},
                    },
                ],
            })
            # Dry-run planned entry with no usage should be ignored
            _write_json(state_dir / "runs/run-planned/result.json", {
                "run_id": "run-planned",
                "status": "planned",
                "completed_at": "2026-12-26T10:05:00+00:00",
                "steps": [{"id": "s1", "work_type": "review"}],
            })

            # 2. Telemetry SQLite + JSONL (including duplicate agentctl run-exec that must deduplicate)
            db_path = state_dir / "knowledge.sqlite3"
            db_path.parent.mkdir(parents=True, exist_ok=True)
            with sqlite3.connect(db_path) as conn:
                conn.execute(
                    """
                    CREATE TABLE telemetry_runs (
                        record_id TEXT PRIMARY KEY,
                        source TEXT,
                        run_id TEXT,
                        provider TEXT,
                        model TEXT,
                        work_type TEXT,
                        role TEXT,
                        recorded_at TEXT,
                        input_tokens INTEGER,
                        cached_input_tokens INTEGER,
                        output_tokens INTEGER,
                        total_tokens INTEGER,
                        cost_usd REAL
                    )
                    """
                )
                conn.execute(
                    "INSERT INTO telemetry_runs VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        "agentctl-dup", "agentctl", "run-exec", "claude", "claude-opus-5-5",
                        "implementation", "worker", "2026-12-26T10:00:00+00:00",
                        5000, 1000, 1500, 7500, None,
                    ),
                )
                conn.execute(
                    "INSERT INTO telemetry_runs VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        "gh-ci-1", "github-actions", "ci-99", "gemini", "gemini-3.8-flash",
                        "review", "worker", "2026-12-26T10:30:00+00:00",
                        2_000_000, 1_000_000, 500_000, 3_500_000, None,
                    ),
                )
                conn.commit()

            # 3. Telemetry JSONL fallback with unknown-pricing metered-api model + codex inclusive cache
            _write_jsonl(state_dir / "telemetry/runs.jsonl", [
                {
                    "record_id": "gh-ci-1",  # duplicate of sqlite row -> must skip
                    "source": "github-actions",
                    "provider": "gemini",
                    "model": "gemini-3.8-flash",
                    "recorded_at": "2026-12-26T10:30:00+00:00",
                    "usage": {"input_tokens": 999},
                },
                {
                    "record_id": "gh-ci-2",
                    "source": "github-actions",
                    "provider": "gemini",
                    "model": "gemini-4-neon",
                    "work_type": "testing",
                    "recorded_at": "2026-12-26T11:00:00+00:00",
                    "usage": {"input_tokens": 10_000, "output_tokens": 2_000},
                },
            ])

            # 4. Router decision log + explicit API usage snapshot
            router_log = root / "router.jsonl"
            _write_jsonl(router_log, [
                {
                    "record_id": "router-1",
                    "recorded_at": "2026-12-26T11:15:00+00:00",
                    "router_provider": "typed-decision",
                    "router_model": "router-mini",
                    "usage": {"input_tokens": 400, "output_tokens": 50, "cost_usd": 0.0012},
                },
            ])

            api_file = root / "api.json"
            _write_json(api_file, {
                "records": [
                    {
                        "id": "gcp-api-1",
                        "source": "gcp-api",
                        "provider": "codex",
                        "model": "gpt-6.2-sol",
                        "billing_mode": "metered-api",
                        "input_usd_per_1m": 2.0,
                        "cached_input_usd_per_1m": 0.5,
                        "output_usd_per_1m": 8.0,
                        "recorded_at": "2026-12-26T11:30:00+00:00",
                        "usage": {
                            "input_tokens": 1_000_000,
                            "cached_input_tokens": 400_000,
                            "output_tokens": 250_000,
                        },
                    }
                ]
            })

            report = uo.collect_usage_overview(
                root=root,
                state_dir=state_dir,
                database=db_path,
                providers_file=providers_path,
                api_usage_paths=[api_file],
                router_log_paths=[router_log],
                include_transcripts=False,
                probe_quota=False,
                now=datetime(2026, 12, 26, 12, 0, tzinfo=timezone.utc),
            )

            self.assertTrue(report["has_data"])
            # 2 steps (run-exec) + 1 sqlite ci (gh-ci-1) + 1 jsonl ci (gh-ci-2) + 1 router + 1 gcp-api = 6
            self.assertEqual(report["total_entries"], 6)
            self.assertEqual(report["sections"]["harness"]["entries"], 2)
            self.assertEqual(report["sections"]["api"]["entries"], 4)

            sub = report["billing_summary"]["subscription_quota"]
            self.assertEqual(sub["entries"], 2)
            self.assertEqual(sub["tokens"]["total_tokens"], 8700)
            self.assertEqual(sub["metered_cost_usd"], 0.0)

            metered = report["billing_summary"]["metered_api"]
            self.assertEqual(metered["entries"], 4)
            self.assertEqual(metered["unknown_pricing_entries"], 1)  # gh-ci-2 (gemini-4-neon has no rates)
            # gh-ci-1: 2*0.50 + 1*0.10 + 0.5*2.00 = 2.10
            # router-1: recorded 0.0012
            # gcp-api-1 (codex inclusive): (1.0-0.4)*2.0 + 0.4*0.5 + 0.25*8.0 = 1.2 + 0.2 + 2.0 = 3.40
            self.assertAlmostEqual(metered["cost_usd"], 5.5012, places=4)
            self.assertAlmostEqual(metered["recorded_cost_usd"], 0.0012, places=4)
            self.assertAlmostEqual(metered["estimated_cost_usd"], 5.50, places=4)

            by_role = {row["role"]: row for row in report["by_role"]}
            self.assertEqual(by_role["orchestrator"]["entries"], 2)  # dispatch + router-1
            self.assertEqual(by_role["worker"]["entries"], 3)  # implement + gh-ci-1 + gh-ci-2
            self.assertEqual(by_role["unknown"]["entries"], 1)  # gcp-api-1 without role/work_type

            rendered_table = uo.render_usage_overview(report, fmt="table")
            self.assertIn("subscription-quota", rendered_table)
            self.assertIn("metered-api", rendered_table)
            self.assertIn("$5.5012 (partial)", rendered_table)
            self.assertIn("pricing unknown", rendered_table)
            self.assertIn("orchestrator", rendered_table)

            rendered_md = uo.render_usage_overview(report, fmt="markdown")
            self.assertIn("| billing_mode |", rendered_md)

    def test_since_filtering_and_cli_invocation(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            state_dir = root / "state"
            api_file = root / "api.jsonl"
            _write_jsonl(api_file, [
                {
                    "id": "old-row",
                    "source": "api",
                    "provider": "gemini",
                    "model": "gemini-3.8-flash",
                    "recorded_at": "2026-12-01T00:00:00+00:00",
                    "usage": {"input_tokens": 100, "output_tokens": 50, "cost_usd": 0.05},
                },
                {
                    "id": "recent-row",
                    "source": "api",
                    "provider": "gemini",
                    "model": "gemini-3.8-flash",
                    "recorded_at": "2026-12-26T10:00:00+00:00",
                    "usage": {"input_tokens": 200, "output_tokens": 100, "cost_usd": 0.10},
                },
            ])

            proc = subprocess.run(
                [
                    sys.executable,
                    str(AGENTS_DIR / "agentctl.py"),
                    "usage",
                    "--overview",
                    "--offline",
                    "--no-transcripts",
                    "--state-dir", str(state_dir),
                    "--api-usage", str(api_file),
                    "--since", "2026-12-20T00:00:00Z",
                    "--format", "json",
                ],
                cwd=ROOT,
                capture_output=True,
                text=True,
                check=True,
                timeout=30,
            )
            payload = json.loads(proc.stdout)
            self.assertEqual(payload["total_entries"], 1)
            self.assertAlmostEqual(payload["billing_summary"]["metered_api"]["cost_usd"], 0.10, places=4)


if __name__ == "__main__":
    unittest.main()
