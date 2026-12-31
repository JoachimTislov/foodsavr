#!/usr/bin/env python3
"""Unit tests for scripts/agents/harness_usage.py."""

from __future__ import annotations

import json
import os
import stat
import subprocess
import sys
import tempfile
import unittest
import urllib.error
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/agents"))
import harness_usage as hu  # noqa: E402

NOW = datetime(2026, 11, 22, 12, 0, 0, tzinfo=timezone.utc)
T3_CODEX_RESET_EPOCH = int(datetime(2026, 12, 31, tzinfo=timezone.utc).timestamp())
T3_LIMITS_REPORT = {
    "readAt": "2026-12-30T20:00:00Z",
    "cached": True,
    "accounts": [
        {
            "id": "acc-claude",
            "driver": "claudeAgent",
            "displayName": "Claude Max",
            "plan": "max5",
            "limits": {
                "checkedAt": "2026-12-30T19:59:00Z",
                "windows": [
                    {
                        "id": "five_hour",
                        "label": "5h",
                        "kind": "session",
                        "usedPercent": 42,
                        "remainingPercent": 58,
                        "resetsAt": "2026-12-30T23:00:00Z",
                        "windowDurationSeconds": 18000,
                        "blocking": True,
                    }
                ],
            },
        },
        {
            "id": "acc-codex",
            "driver": "codex",
            "displayName": "Codex Pro",
            "plan": "pro",
            "limits": {
                "checkedAt": "2026-12-30T19:58:00Z",
                "windows": [
                    {
                        "id": "weekly",
                        "label": "7d",
                        "kind": "weekly",
                        "remainingPercent": 25,
                        "resetsAt": T3_CODEX_RESET_EPOCH,
                        "windowDurationSeconds": 604800,
                    }
                ],
            },
        },
        {
            "id": "acc-antigravity",
            "driver": "antigravity",
            "displayName": "Antigravity",
            "plan": "free",
            "limits": {
                "checkedAt": "2026-12-30T19:57:00Z",
                "windows": [
                    {
                        "id": "five_hour",
                        "label": "5h",
                        "kind": "session",
                        "usedPercent": 10,
                        "resetsAt": "2026-12-30T22:00:00Z",
                        "windowDurationSeconds": 18000,
                        "blocking": True,
                    },
                    {
                        "id": "extra",
                        "label": "extra",
                        "kind": "session",
                        "usedPercent": 99,
                        "resetsAt": "2026-12-30T21:00:00Z",
                        "blocking": False,
                    },
                ],
            },
        },
    ],
}


def _write_exec(path: Path, body: str) -> Path:
    path.write_text(body, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR)
    return path


class AntigravityRefreshTest(unittest.TestCase):
    def test_expired_login_is_refreshed_by_the_native_cli(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            token_path = home / ".gemini/antigravity-cli/antigravity-oauth-token"
            token_path.parent.mkdir(parents=True)
            token_path.write_text(json.dumps({"token": {"access_token": "expired"}}))
            _write_exec(
                home / "agy",
                f"#!{sys.executable}\n"
                "from pathlib import Path\n"
                f"Path({str(token_path)!r}).write_text("
                + repr(json.dumps({"token": {"access_token": "refreshed"}})) + ")\n",
            )

            def quota(url, token, payload, timeout):
                if token == "expired":
                    raise urllib.error.HTTPError(url, 401, "Unauthorized", {}, None)
                return {"buckets": [{"remainingFraction": 0.8}]}

            env = {**os.environ, "HOME": tmp, "PATH": tmp}
            result = hu.probe_antigravity(env=env, now=NOW, http_post=quota)
            self.assertEqual(result.min_remaining_percent(NOW), 80.0)

    def test_rejected_login_reports_one_owner_action(self):
        with tempfile.TemporaryDirectory() as tmp:
            token_path = Path(tmp) / "token"
            token_path.write_text('{"access_token": "invalid"}')

            def quota(url, token, payload, timeout):
                raise urllib.error.HTTPError(url, 403, "Forbidden", {}, None)

            result = hu.probe_antigravity(token_path=token_path, now=NOW, http_post=quota)
            self.assertEqual(result.error, "Owner action: sign in again with agy.")


class UsageWindowTest(unittest.TestCase):
    def test_exhausted_respects_threshold_and_reset_time(self):
        future = hu.iso_utc(NOW + timedelta(hours=2))
        past = hu.iso_utc(NOW - timedelta(minutes=1))
        full = hu.UsageWindow("w1", "5h", used_percent=96.0, resets_at=future)
        self.assertTrue(full.is_exhausted(NOW))
        self.assertEqual(full.remaining_percent(NOW), 4.0)

        already_reset = hu.UsageWindow("w2", "5h", used_percent=100.0, resets_at=past)
        self.assertFalse(already_reset.is_exhausted(NOW))
        self.assertEqual(already_reset.remaining_percent(NOW), 100.0)

        extra = hu.UsageWindow("w3", "extra", used_percent=100.0, resets_at=future, is_extra_usage=True)
        self.assertFalse(extra.is_exhausted(NOW))

        disabled = hu.UsageWindow("w4", "5h", used_percent=10.0, disabled=True)
        self.assertTrue(disabled.is_exhausted(NOW))
        self.assertEqual(disabled.remaining_percent(NOW), 0.0)


class AntigravityParserAndProbeTest(unittest.TestCase):
    def test_parse_quota_summary_and_untouched_reset_omission(self):
        untouched_reset = hu.iso_utc(NOW + timedelta(minutes=300))
        active_reset = hu.iso_utc(NOW + timedelta(minutes=120))
        payload = {
            "groups": [
                {
                    "label": "Gemini Pro",
                    "buckets": [
                        {"bucketId": "pro-5h", "window": "5h", "remainingFraction": 1.0, "resetTime": untouched_reset},
                        {"bucketId": "pro-weekly", "window": "weekly", "remainingFraction": 0.35, "resetTime": active_reset},
                    ],
                }
            ],
            "buckets": [{"bucketId": "disabled-b", "window": "5h", "disabled": True}],
        }
        windows = hu.parse_antigravity_quota_summary(payload, now=NOW)
        by_id = {w.id: w for w in windows}
        self.assertEqual(by_id["pro-5h"].used_percent, 0.0)
        self.assertIsNone(by_id["pro-5h"].resets_at)
        self.assertEqual(by_id["pro-weekly"].used_percent, 65.0)
        self.assertEqual(by_id["pro-weekly"].resets_at, active_reset)
        self.assertTrue(by_id["disabled-b"].disabled)
        self.assertEqual(by_id["disabled-b"].used_percent, 100.0)

    def test_parse_available_models_aggregates_worst_fraction(self):
        payload = {
            "models": {
                "gemini-2.5-pro": {
                    "quotaInfo": {"remainingFraction": 0.8, "resetTime": "2026-11-22T15:00:00Z"},
                    "weeklyQuotaInfo": {"remainingFraction": 0.9, "resetTime": "2026-11-28T00:00:00Z"},
                },
                "gemini-3-pro": {
                    "quotaInfo": {"remainingFraction": 0.2, "resetTime": "2026-11-22T14:00:00Z"},
                },
            }
        }
        windows = hu.parse_antigravity_available_models(payload, now=NOW)
        by_id = {w.id: w for w in windows}
        self.assertEqual(by_id["antigravity-5h"].used_percent, 80.0)
        self.assertEqual(by_id["antigravity-5h"].model_id, "gemini-3-pro")
        self.assertEqual(by_id["antigravity-weekly"].used_percent, 10.0)

    def test_probe_antigravity_api_key_unmetered_and_fallback_endpoint(self):
        with tempfile.TemporaryDirectory() as tmp:
            missing = Path(tmp) / "missing-token"
            snap_api = hu.probe_antigravity(token_path=missing, env={"GEMINI_API_KEY": "test-key"}, now=NOW)
            self.assertEqual(snap_api.status, "unmetered")
            self.assertEqual(snap_api.auth_mode, "api_key")

            snap_none = hu.probe_antigravity(token_path=missing, env={}, now=NOW)
            self.assertEqual(snap_none.status, "unavailable")

            tok = Path(tmp) / "antigravity-oauth-token"
            tok.write_text(json.dumps({"token": {"access_token": "secret-access"}}), encoding="utf-8")
            calls: list[str] = []

            def fake_post(url: str, token: str, payload: dict, timeout: float) -> dict:
                calls.append(url)
                self.assertEqual(token, "secret-access")
                if "retrieveUserQuotaSummary" in url:
                    raise OSError("summary unavailable")
                return {"models": {"gemini-3-pro": {"quotaInfo": {"remainingFraction": 0.6, "resetTime": "2026-11-22T16:00:00Z"}}}}

            snap_ok = hu.probe_antigravity(token_path=tok, env={}, now=NOW, http_post=fake_post)
            self.assertEqual(snap_ok.status, "ok")
            self.assertEqual(snap_ok.min_remaining_percent(NOW), 60.0)
            self.assertTrue(any("fetchAvailableModels" in c for c in calls))

    def test_ignores_third_party_claude_and_gpt_quota_buckets(self):
        reset_time = hu.iso_utc(NOW + timedelta(hours=4))
        summary_payload = {
            "groups": [
                {
                    "label": "Gemini Models",
                    "buckets": [
                        {"bucketId": "gemini-weekly", "label": "Weekly", "window": "weekly", "remainingFraction": 0.77, "resetTime": reset_time},
                        {"bucketId": "gemini-5h", "label": "5-Hour", "window": "5h", "remainingFraction": 0.68, "resetTime": reset_time},
                    ],
                },
                {
                    "label": "Claude and GPT models",
                    "buckets": [
                        {"bucketId": "3p-weekly", "label": "Weekly", "window": "weekly", "remainingFraction": 0.0, "resetTime": reset_time},
                        {"bucketId": "3p-5h", "label": "5-Hour", "window": "5h", "disabled": True},
                    ],
                },
            ]
        }
        windows = hu.parse_antigravity_quota_summary(summary_payload, now=NOW)
        self.assertEqual([w.id for w in windows], ["gemini-weekly", "gemini-5h"])
        snap = hu.HarnessUsageSnapshot("antigravity", "ok", tuple(windows), fetched_at=hu.iso_utc(NOW))
        self.assertFalse(snap.exhausted(NOW))
        self.assertEqual(snap.min_remaining_percent(NOW), 68.0)

        models_payload = {
            "models": {
                "gemini-3-pro": {
                    "modelProvider": "MODEL_PROVIDER_GOOGLE",
                    "quotaInfo": {"remainingFraction": 0.68, "resetTime": reset_time},
                    "weeklyQuotaInfo": {"remainingFraction": 0.77, "resetTime": reset_time},
                },
                "claude-sonnet-4-6": {
                    "modelProvider": "MODEL_PROVIDER_ANTHROPIC",
                    "quotaInfo": {},
                    "weeklyQuotaInfo": {"remainingFraction": 0.0, "resetTime": reset_time},
                },
                "gpt-oss-120b-medium": {
                    "modelProvider": "MODEL_PROVIDER_OPENAI",
                    "quotaInfo": {"remainingFraction": 0.0, "resetTime": reset_time},
                },
            }
        }
        model_windows = hu.parse_antigravity_available_models(models_payload, now=NOW)
        by_id = {w.id: w for w in model_windows}
        self.assertEqual(by_id["antigravity-5h"].used_percent, 32.0)
        self.assertEqual(by_id["antigravity-weekly"].used_percent, 23.0)


class CodexParserAndProbeTest(unittest.TestCase):
    def test_parse_codex_rate_limits_prefers_codex_bucket_and_free_monthly_label(self):
        reset_epoch = int((NOW + timedelta(hours=3)).timestamp())
        payload = {
            "jsonrpc": "2.0",
            "id": 2,
            "result": {
                "rateLimitsByLimitId": {
                    "codex": {
                        "planType": "free",
                        "primary": {"usedPercent": 40, "windowDurationMins": 43200, "resetsAt": reset_epoch},
                        "secondary": {"usedPercent": 25, "windowDurationMins": 10080, "resetsAt": reset_epoch},
                        "individualLimit": {"remainingPercent": 70, "resetsAt": reset_epoch},
                    }
                }
            },
        }
        windows, plan_type = hu.parse_codex_rate_limits(payload)
        self.assertEqual(plan_type, "free")
        by_id = {w.id: w for w in windows}
        self.assertEqual(by_id["codex-primary"].label, "monthly")
        self.assertEqual(by_id["codex-primary"].used_percent, 40.0)
        self.assertEqual(by_id["codex-secondary"].used_percent, 25.0)
        self.assertEqual(by_id["codex-individual"].used_percent, 30.0)

    def test_probe_codex_stdio_jsonrpc(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            reset_epoch = int((NOW + timedelta(hours=4)).timestamp())
            script = (
                f"#!{sys.executable}\n"
                "import json, sys\n"
                "for line in sys.stdin:\n"
                "    msg = json.loads(line)\n"
                "    if msg.get('method') == 'initialize':\n"
                "        print(json.dumps({'jsonrpc': '2.0', 'id': msg['id'], 'result': {}}), flush=True)\n"
                "    elif msg.get('method') == 'account/rateLimits/read':\n"
                f"        print(json.dumps({{'jsonrpc': '2.0', 'id': msg['id'], 'result': {{'rateLimits': {{'planType': 'pro', 'primary': {{'usedPercent': 20, 'windowDurationMins': 300, 'resetsAt': {reset_epoch}}}}}}}}}), flush=True)\n"
                "        break\n"
            )
            _write_exec(bin_dir / "codex", script)
            home = Path(tmp) / "home"
            (home / ".codex").mkdir(parents=True)
            (home / ".codex" / "auth.json").write_text("{}", encoding="utf-8")
            env = {"PATH": str(bin_dir), "HOME": str(home)}
            snap = hu.probe_codex(timeout=3.0, env=env, now=NOW)
            self.assertEqual(snap.status, "ok")
            self.assertEqual(snap.plan_type, "pro")
            self.assertEqual(snap.min_remaining_percent(NOW), 80.0)


class ClaudeParserAndProbeTest(unittest.TestCase):
    def test_parse_claude_usage_windows(self):
        payload = {
            "type": "control_response",
            "response": {
                "request_id": "1",
                "subtype": "success",
                "response": {
                    "rate_limits": {
                        "five_hour": {"utilization": 55.5, "resets_at": "2026-11-22T15:00:00Z"},
                        "seven_day": {"utilization": 30.0, "resets_at": "2026-11-28T00:00:00Z"},
                        "seven_day_sonnet": {"utilization": 12.0, "resets_at": "2026-11-28T00:00:00Z"},
                    },
                    "extra_usage": {"is_enabled": True, "utilization": 100.0},
                },
            },
        }
        windows = hu.parse_claude_usage(payload)
        by_id = {w.id: w for w in windows}
        self.assertEqual(by_id["claude-five_hour"].used_percent, 55.5)
        self.assertEqual(by_id["claude-seven_day"].used_percent, 30.0)
        self.assertEqual(by_id["claude-seven_day_sonnet"].model_id, "sonnet")
        self.assertTrue(by_id["claude-extra-usage"].is_extra_usage)

    def test_probe_claude_stream_json_control_request(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            script = (
                f"#!{sys.executable}\n"
                "import json, sys\n"
                "for line in sys.stdin:\n"
                "    msg = json.loads(line)\n"
                "    if msg.get('type') == 'control_request':\n"
                "        resp = {'type': 'control_response', 'response': {'request_id': msg['request_id'], 'subtype': 'success', 'response': {'rate_limits': {'five_hour': {'utilization': 15, 'resets_at': '2026-11-22T16:00:00Z'}}}}}\n"
                "        print(json.dumps(resp), flush=True)\n"
                "        break\n"
            )
            _write_exec(bin_dir / "claude", script)
            env = {"PATH": str(bin_dir), "HOME": tmp, "CLAUDE_CODE_OAUTH_TOKEN": "tok"}
            snap = hu.probe_claude(timeout=3.0, env=env, now=NOW)
            self.assertEqual(snap.status, "ok")
            self.assertEqual(snap.min_remaining_percent(NOW), 85.0)

    def test_probe_claude_falls_back_to_oauth_usage_api_when_cli_omits_rate_limits(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            script = (
                f"#!{sys.executable}\n"
                "import json, sys\n"
                "for line in sys.stdin:\n"
                "    msg = json.loads(line)\n"
                "    if msg.get('type') == 'control_request':\n"
                "        resp = {'type': 'control_response', 'response': {'request_id': msg['request_id'], 'subtype': 'success', 'response': {'rate_limits_available': False, 'rate_limits': None}}}\n"
                "        print(json.dumps(resp), flush=True)\n"
                "        break\n"
            )
            _write_exec(bin_dir / "claude", script)
            env = {"PATH": str(bin_dir), "HOME": tmp, "CLAUDE_CODE_OAUTH_TOKEN": "oauth-secret"}
            seen: list[tuple[str, str]] = []

            def fake_get(url: str, token: str, timeout: float) -> dict:
                seen.append((url, token))
                return {
                    "five_hour": {"utilization": 8.0, "resets_at": "2026-11-22T16:00:00Z"},
                    "seven_day": {"utilization": 42.0, "resets_at": "2026-11-28T00:00:00Z"},
                }

            snap = hu.probe_claude(timeout=3.0, env=env, now=NOW, http_get=fake_get)
            self.assertEqual(snap.status, "ok")
            self.assertEqual(seen, [(hu.CLAUDE_OAUTH_USAGE_URL, "oauth-secret")])
            self.assertEqual(snap.min_remaining_percent(NOW), 58.0)


class RankingTest(unittest.TestCase):
    def _snap(self, provider: str, used: float | None, status: str = "ok", auth_mode: str = "subscription") -> hu.HarnessUsageSnapshot:
        future = hu.iso_utc(NOW + timedelta(hours=2))
        windows = (hu.UsageWindow(f"{provider}-5h", "5h", used_percent=used, resets_at=future),) if used is not None else ()
        return hu.HarnessUsageSnapshot(provider=provider, status=status, windows=windows, auth_mode=auth_mode, fetched_at=hu.iso_utc(NOW))

    def test_skips_exhausted_and_picks_highest_headroom_with_order_tiebreak(self):
        snaps = {
            "claude": self._snap("claude", 98.0),  # exhausted
            "codex": self._snap("codex", 40.0),    # 60% remaining
            "antigravity": self._snap("antigravity", 20.0),  # 80% remaining
        }
        eligible, meta = hu.rank_providers_by_quota(["claude", "codex", "antigravity"], snaps, now=NOW)
        self.assertEqual(eligible, ["antigravity", "codex"])
        self.assertIn("claude", meta["skipped"])
        self.assertTrue(meta["has_live_quota"])
        self.assertFalse(meta["all_exhausted"])

        # Tie-break preserves original candidate order
        tied = {
            "claude": self._snap("claude", 25.0),
            "codex": self._snap("codex", 25.0),
        }
        eligible_tied, _ = hu.rank_providers_by_quota(["claude", "codex"], tied, now=NOW)
        self.assertEqual(eligible_tied, ["claude", "codex"])

    def test_fail_open_preserves_order_when_all_probes_error(self):
        snaps = {
            "claude": self._snap("claude", None, status="error"),
            "codex": self._snap("codex", None, status="unavailable"),
        }
        eligible, meta = hu.rank_providers_by_quota(["claude", "codex"], snaps, now=NOW)
        self.assertEqual(eligible, ["claude", "codex"])
        self.assertFalse(meta["has_live_quota"])
        self.assertFalse(meta["all_exhausted"])

    def test_all_exhausted_returns_empty_eligible(self):
        snaps = {
            "claude": self._snap("claude", 99.0),
            "codex": self._snap("codex", 96.0),
        }
        eligible, meta = hu.rank_providers_by_quota(["claude", "codex"], snaps, now=NOW)
        self.assertEqual(eligible, [])
        self.assertTrue(meta["all_exhausted"])
        self.assertEqual(set(meta["skipped"]), {"claude", "codex"})


class T3UsageBridgeTest(unittest.TestCase):
    @staticmethod
    def _fake_t3_env(tmp: str, stdout: str, exit_code: int = 0) -> dict[str, str]:
        bin_dir = Path(tmp) / "bin"
        bin_dir.mkdir(parents=True, exist_ok=True)
        payload_file = Path(tmp) / "t3-stdout.txt"
        payload_file.write_text(stdout, encoding="utf-8")
        script = (
            f"#!{sys.executable}\n"
            "import sys\n"
            f"sys.stdout.write(open({str(payload_file)!r}, encoding='utf-8').read())\n"
            f"sys.exit({exit_code})\n"
        )
        _write_exec(bin_dir / "t3", script)
        return {"PATH": str(bin_dir)}

    def test_parses_limits_report_for_claude_codex_and_antigravity(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = self._fake_t3_env(tmp, json.dumps(T3_LIMITS_REPORT))
            snaps = hu.probe_t3_usage_limits(["claude", "codex", "antigravity"], env=env, now=NOW)
        self.assertEqual(set(snaps), {"claude", "codex", "antigravity"})

        claude = snaps["claude"]
        self.assertEqual(
            (claude.status, claude.source, claude.plan_type, claude.auth_mode),
            ("ok", "t3-cli", "max5", "subscription"),
        )
        self.assertEqual(claude.fetched_at, "2026-12-30T19:59:00Z")
        window = claude.windows[0]
        self.assertEqual((window.id, window.label, window.used_percent), ("five_hour", "5h", 42.0))
        self.assertEqual(window.window_duration_mins, 300)
        self.assertEqual(window.resets_at, "2026-12-30T23:00:00Z")
        self.assertTrue(window.blocking)
        self.assertEqual(claude.min_remaining_percent(NOW), 58.0)

        codex = snaps["codex"]
        codex_window = codex.windows[0]
        self.assertEqual(codex.plan_type, "pro")
        self.assertEqual(codex.fetched_at, "2026-12-30T19:58:00Z")
        self.assertEqual(codex_window.used_percent, 75.0)  # 100 - remainingPercent fallback
        self.assertEqual(codex_window.window_duration_mins, 10080)
        self.assertEqual(codex_window.resets_at, "2026-12-31T00:00:00Z")  # epoch resetsAt
        self.assertTrue(codex_window.blocking)  # absent blocking flag defaults to blocking

        antigravity = snaps["antigravity"]
        self.assertEqual(len(antigravity.windows), 2)
        self.assertEqual(antigravity.min_remaining_percent(NOW), 90.0)  # non-blocking 99% window excluded
        self.assertFalse(antigravity.exhausted(NOW))

    def test_normalizes_driver_aliases_and_skips_unknown_drivers(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = self._fake_t3_env(tmp, "{}")
            report = {
                "readAt": "2026-12-30T20:00:00Z",
                "accounts": [
                    {"driver": "claude-code", "limits": {"windows": [{"id": "five_hour", "usedPercent": 30}]}},
                    {"driver": "claude", "limits": {"windows": [{"id": "five_hour", "usedPercent": 10}]}},
                    {"driver": "cursor", "limits": {"windows": [{"id": "monthly", "usedPercent": 5}]}},
                    {"driver": "unknown-harness", "limits": {"windows": [{"id": "x", "usedPercent": 1}]}},
                    {"driver": "codex", "limits": {"windows": []}},
                ],
            }
            snaps = hu.probe_t3_usage_limits(
                ["claude", "cursor"], env=env, now=NOW, runner=lambda argv, env, timeout: json.dumps(report),
            )
        self.assertEqual(set(snaps), {"claude", "cursor"})
        self.assertEqual(snaps["claude"].windows[0].used_percent, 30.0)  # first account for a driver wins
        self.assertEqual(snaps["cursor"].windows[0].used_percent, 5.0)

    def test_probe_all_uses_t3_snapshot_and_probes_the_rest_directly(self):
        from unittest.mock import patch

        t3_snap = hu.HarnessUsageSnapshot(
            "claude", "ok", (hu.UsageWindow("five_hour", "5h", 42.0, resets_at=hu.iso_utc(NOW + timedelta(hours=2))),),
            fetched_at=hu.iso_utc(NOW), source="t3-cli",
        )
        direct_snap = hu.HarnessUsageSnapshot(
            "codex", "ok", (hu.UsageWindow("codex-5h", "5h", 25.0),), fetched_at=hu.iso_utc(NOW),
        )
        with patch.object(hu, "probe_t3_usage_limits", return_value={"claude": t3_snap}) as t3_probe, \
                patch.object(hu, "probe_provider", return_value=direct_snap) as direct:
            snapshots = hu.probe_all(["claude", "codex"], env={}, now=NOW)
        self.assertIs(snapshots["claude"], t3_snap)
        self.assertIs(snapshots["codex"], direct_snap)
        t3_probe.assert_called_once_with(
            ["claude", "codex"], timeout=hu.DEFAULT_TIMEOUT_SECONDS, env={}, now=NOW,
        )
        direct.assert_called_once_with("codex", timeout=hu.DEFAULT_TIMEOUT_SECONDS, env={}, now=NOW)

    def test_probe_all_end_to_end_uses_t3_for_covered_providers(self):
        with tempfile.TemporaryDirectory() as tmp:
            report = {"readAt": T3_LIMITS_REPORT["readAt"], "accounts": [T3_LIMITS_REPORT["accounts"][0]]}
            env = self._fake_t3_env(tmp, json.dumps(report))
            snapshots = hu.probe_all(["claude", "codex"], env=env, now=NOW)
        self.assertEqual(snapshots["claude"].source, "t3-cli")
        self.assertEqual(snapshots["claude"].min_remaining_percent(NOW), 58.0)
        self.assertEqual(snapshots["codex"].status, "unavailable")  # no codex binary on the fake PATH

    def test_t3_probe_failures_fail_open_to_direct_probes(self):
        from unittest.mock import patch

        direct_snap = hu.HarnessUsageSnapshot(
            "claude", "ok", (hu.UsageWindow("claude-5h", "5h", 25.0),), fetched_at=hu.iso_utc(NOW),
        )
        for failure in (
            subprocess.CalledProcessError(1, ["t3", "usage", "limits"]),  # e.g. ServerOwnsDatabaseError
            subprocess.TimeoutExpired(cmd=["t3", "usage", "limits"], timeout=hu.DEFAULT_TIMEOUT_SECONDS),
        ):
            with self.subTest(failure=type(failure).__name__):
                with patch.object(hu, "probe_t3_usage_limits", side_effect=failure), \
                        patch.object(hu, "probe_provider", return_value=direct_snap) as direct:
                    snapshots = hu.probe_all(["claude"], env={}, now=NOW)
                self.assertIs(snapshots["claude"], direct_snap)
                direct.assert_called_once_with("claude", timeout=hu.DEFAULT_TIMEOUT_SECONDS, env={}, now=NOW)
        for stdout in ("ServerOwnsDatabaseError: another process owns the database", "not json", "[]", '"text"', '{"accounts": "nope"}'):
            with self.subTest(stdout=stdout), tempfile.TemporaryDirectory() as tmp:
                env = self._fake_t3_env(tmp, "{}")
                self.assertEqual(hu.probe_t3_usage_limits(
                    ["claude"], env=env, now=NOW, runner=lambda argv, env, timeout: stdout,
                ), {})
        # probe_all falls back to direct probes when T3 reports nothing at all
        with patch.object(hu, "probe_t3_usage_limits", return_value={}) as t3_probe, \
                patch.object(hu, "probe_provider", return_value=direct_snap) as direct:
            snapshots = hu.probe_all(["claude", "codex"], env={}, now=NOW)
        self.assertEqual(t3_probe.call_count, 1)
        self.assertEqual({call.args[0] for call in direct.call_args_list}, {"claude", "codex"})
        self.assertTrue(all(snap is direct_snap for snap in snapshots.values()))

    def test_t3_nonzero_exit_fails_open_end_to_end(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = self._fake_t3_env(
                tmp, "ServerOwnsDatabaseError: Another T3 Code process owns the database.", exit_code=1,
            )
            self.assertEqual(hu.probe_t3_usage_limits(["claude"], env=env, now=NOW), {})

    def test_opt_out_flags_never_invoke_t3(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            marker = Path(tmp) / "invoked"
            _write_exec(
                bin_dir / "t3",
                f"#!{sys.executable}\nfrom pathlib import Path\nPath({str(marker)!r}).write_text('x')\n",
            )
            for extra in (
                {"GITHUB_ACTIONS": "true"},
                {"FOODSAVR_DISABLE_T3_USAGE": "1"},
                {"FOODSAVR_DISABLE_T3_USAGE": "true"},
                {"FOODSAVR_DISABLE_T3_USAGE": "YES"},
            ):
                with self.subTest(extra=extra):
                    env = {"PATH": str(bin_dir), **extra}
                    self.assertEqual(hu.probe_t3_usage_limits(["claude"], env=env, now=NOW), {})
                    self.assertFalse(marker.exists())

    def test_missing_t3_binary_is_skipped_without_runner(self):
        with tempfile.TemporaryDirectory() as tmp:
            empty = Path(tmp) / "empty"
            empty.mkdir()
            self.assertEqual(hu.probe_t3_usage_limits(["claude"], env={"PATH": str(empty)}, now=NOW), {})
            # An explicitly supplied env without PATH must not leak the real PATH.
            self.assertEqual(hu.probe_t3_usage_limits(["claude"], env={"HOME": tmp}, now=NOW), {})

    def test_t3_snapshots_exhaust_and_rank_like_direct_probes(self):
        reset = hu.iso_utc(NOW + timedelta(hours=2))
        report = {
            "readAt": "2026-12-30T20:00:00Z",
            "accounts": [
                {"driver": "claudeAgent", "limits": {"checkedAt": "2026-12-30T19:59:00Z", "windows": [
                    {"id": "five_hour", "label": "5h", "usedPercent": 97, "resetsAt": reset, "blocking": True},
                ]}},
                {"driver": "codex", "limits": {"checkedAt": "2026-12-30T19:58:00Z", "windows": [
                    {"id": "weekly", "label": "7d", "usedPercent": 40, "resetsAt": reset, "blocking": True},
                ]}},
            ],
        }
        with tempfile.TemporaryDirectory() as tmp:
            env = self._fake_t3_env(tmp, json.dumps(report))
            snaps = hu.probe_t3_usage_limits(["claude", "codex"], env=env, now=NOW)
        eligible, meta = hu.rank_providers_by_quota(["claude", "codex"], snaps, now=NOW)
        self.assertEqual(eligible, ["codex"])
        self.assertIn("claude", meta["skipped"])
        self.assertEqual(meta["headroom"]["claude"], 0.0)
        self.assertEqual(meta["headroom"]["codex"], 60.0)
        self.assertTrue(meta["has_live_quota"])
        self.assertEqual(hu.earliest_quota_reset(["claude"], snaps, now=NOW), reset)


class QuotaCacheTest(unittest.TestCase):
    def test_reuses_quota_until_expiry_or_account_change(self):
        from unittest.mock import patch

        with tempfile.TemporaryDirectory() as tmp, patch.object(hu, "probe_provider") as probe:
            probe.side_effect = [
                hu.HarnessUsageSnapshot("codex", "ok", (hu.UsageWindow("5h", "5h", used),))
                for used in (8, 17, 30)
            ]
            env = {"HOME": tmp, "OPENAI_API_KEY": "first"}
            options = {"cache_dir": Path(tmp), "env": env}
            self.assertEqual(hu.probe_all(["codex"], now=NOW, **options)["codex"].min_remaining_percent(NOW), 92)
            self.assertEqual(hu.probe_all(["codex"], now=NOW, **options)["codex"].min_remaining_percent(NOW), 92)
            env["OPENAI_API_KEY"] = "second"
            self.assertEqual(hu.probe_all(["codex"], now=NOW, **options)["codex"].min_remaining_percent(NOW), 83)
            later = NOW + timedelta(minutes=2)
            self.assertEqual(hu.probe_all(["codex"], now=later, **options)["codex"].min_remaining_percent(later), 70)


class QuotaErrorTest(unittest.TestCase):
    def test_provider_usage_limit_signals_and_resets(self):
        cases = [
            ("You've hit your limit · resets 4pm (Europe/Oslo)", "2026-11-22T15:00:00Z"),
            ({"code": "usage_limit_reached", "resets_at": NOW.timestamp() + 3600}, "2026-11-22T13:00:00Z"),
            ({"code": 429, "status": "RESOURCE_EXHAUSTED", "message": "Quota exceeded",
              "details": [{"metadata": {"quotaResetTimeStamp": "2026-11-22T16:00:00+01:00"}}]},
             "2026-11-22T15:00:00Z"),
            ("Usage limit reached. Try again in 1h 30m", "2026-11-22T13:30:00Z"),
            ("2026-11-22T12:00:01Z Usage limit reached.\nResets at 2026-11-22T13:00:00Z", "2026-11-22T13:00:00Z"),
            ("unexpected status 429 Too Many Requests", None),
            ("insufficient_quota", None),
        ]
        for error, reset in cases:
            with self.subTest(error=error):
                expected = {"failure_kind": "quota_exhausted"}
                if reset:
                    expected["resets_at"] = reset
                self.assertEqual(hu.quota_error_details(error, now=NOW), expected)

    def test_generic_failures_are_not_usage_limits(self):
        for error in ("quota probe credential missing", "HTTP 401", "failure at line 429", "disk quota exceeded"):
            with self.subTest(error=error):
                self.assertEqual(hu.quota_error_details(error, now=NOW), {})


class ResolveStepRouteQuotaTest(unittest.TestCase):
    def test_resolve_step_route_prefers_highest_headroom_and_skips_exhausted(self):
        import agentctl  # noqa: E402

        workflow = {"id": "implement-issue", "permissions": {"filesystem": "workspace-write", "network": "none", "git": "branch-write", "github": "none"}}
        step = {"id": "implement", "role": "engineer", "prompt": "implement feature"}
        specs = agentctl.provider_specs()
        router = agentctl.load_json(agentctl.ROUTER)
        future = hu.iso_utc(hu.utc_now() + timedelta(hours=2))
        snaps = {
            "claude": hu.HarnessUsageSnapshot("claude", "ok", (hu.UsageWindow("c5", "5h", 97.0, resets_at=future),)),
            "codex": hu.HarnessUsageSnapshot("codex", "ok", (hu.UsageWindow("x5", "5h", 45.0, resets_at=future),)),
            "antigravity": hu.HarnessUsageSnapshot("antigravity", "ok", (hu.UsageWindow("a5", "5h", 15.0, resets_at=future),)),
        }
        decision, _, reason = agentctl.resolve_step_route(
            workflow, step, ["claude", "codex", "antigravity"], specs, router, quota_snapshots=snaps,
        )
        self.assertIsNotNone(decision)
        assert decision is not None
        self.assertEqual(decision.provider, "antigravity")
        self.assertEqual(decision.source, "quota-headroom")
        self.assertIn("quota-headroom:antigravity:85pct", reason)

    def test_resolve_step_route_returns_none_when_all_exhausted(self):
        import agentctl  # noqa: E402

        workflow = {"id": "implement-issue", "permissions": {"filesystem": "workspace-write", "network": "none", "git": "branch-write", "github": "none"}}
        step = {"id": "implement", "role": "engineer", "prompt": "implement feature"}
        specs = agentctl.provider_specs()
        router = agentctl.load_json(agentctl.ROUTER)
        future = hu.iso_utc(hu.utc_now() + timedelta(hours=2))
        snaps = {
            "claude": hu.HarnessUsageSnapshot("claude", "ok", (hu.UsageWindow("c5", "5h", 99.0, resets_at=future),)),
            "codex": hu.HarnessUsageSnapshot("codex", "ok", (hu.UsageWindow("x5", "5h", 98.0, resets_at=future),)),
        }
        decision, _, reason = agentctl.resolve_step_route(
            workflow, step, ["claude", "codex"], specs, router, quota_snapshots=snaps,
        )
        self.assertIsNone(decision)
        self.assertEqual(reason, "all-providers-quota-exhausted")

    def test_resolve_step_route_honors_a_pin_and_flags_its_bypass(self):
        import agentctl  # noqa: E402

        workflow = {"id": "implement-issue", "permissions": {"filesystem": "workspace-write", "network": "none", "git": "branch-write", "github": "none"}}
        step = {"id": "implement", "role": "engineer", "prompt": "implement feature"}
        specs = agentctl.provider_specs()
        router = agentctl.load_json(agentctl.ROUTER)
        future = hu.iso_utc(hu.utc_now() + timedelta(hours=2))
        snaps = {
            "claude": hu.HarnessUsageSnapshot("claude", "ok", (hu.UsageWindow("c5", "5h", 20.0, resets_at=future),)),
            "codex": hu.HarnessUsageSnapshot("codex", "ok", (hu.UsageWindow("x5", "5h", 45.0, resets_at=future),)),
            "antigravity": hu.HarnessUsageSnapshot("antigravity", "ok", (
                hu.UsageWindow("a5", "5h", 15.0, resets_at=future),
                hu.UsageWindow("aw", "weekly", 99.0, window_duration_mins=10080, resets_at=future),
            )),
        }
        # Pin wins over the headroom leader while it has headroom in every blocking window.
        events: list[dict] = []
        decision, _, _ = agentctl.resolve_step_route(
            workflow, step, ["claude", "codex", "antigravity"], specs, router,
            quota_snapshots=snaps, quota_events=events, pin="claude",
        )
        self.assertIsNotNone(decision)
        assert decision is not None
        self.assertEqual(decision.provider, "claude")
        self.assertFalse(any(e.get("pin_bypassed") for e in events))
        # Pin exhausted in the weekly window: fall back to the headroom order and flag the bypass.
        events.clear()
        decision, _, _ = agentctl.resolve_step_route(
            workflow, step, ["claude", "codex", "antigravity"], specs, router,
            quota_snapshots=snaps, quota_events=events, pin="antigravity",
        )
        self.assertIsNotNone(decision)
        assert decision is not None
        self.assertEqual(decision.provider, "claude")
        self.assertTrue(any(e.get("pin_bypassed") for e in events))
        # Unknown pin fails closed to auto with a warning event.
        events.clear()
        decision, _, _ = agentctl.resolve_step_route(
            workflow, step, ["claude", "codex"], specs, router,
            quota_snapshots=snaps, quota_events=events, pin="bogus",
        )
        self.assertIsNotNone(decision)
        assert decision is not None
        self.assertEqual(decision.provider, "claude")
        self.assertTrue(any(e.get("type") == "quota_pin_unknown" for e in events))


class ResolveRouteTest(unittest.TestCase):
    """The one shared quota-aware decision point (#945)."""

    @staticmethod
    def _snap(provider: str, used: float | None = None, status: str = "ok", weekly: float | None = None) -> hu.HarnessUsageSnapshot:
        future = hu.iso_utc(NOW + timedelta(hours=2))
        windows = []
        if used is not None:
            windows.append(hu.UsageWindow(f"{provider}-5h", "5h", used, window_duration_mins=300, resets_at=future))
        if weekly is not None:
            windows.append(hu.UsageWindow(f"{provider}-weekly", "weekly", weekly, window_duration_mins=10080, resets_at=future))
        return hu.HarnessUsageSnapshot(provider, status, tuple(windows), fetched_at=hu.iso_utc(NOW))

    def _snaps(self) -> dict[str, hu.HarnessUsageSnapshot]:
        # The 2026-12-19 failure mode: antigravity weekly at 99%, claude snapshot unreadable.
        return {
            "antigravity": self._snap("antigravity", used=10.0, weekly=99.0),
            "claude": self._snap("claude", status="error"),
            "codex": self._snap("codex", used=40.0),
        }

    def test_orders_by_headroom_and_never_selects_error_over_readable_unexhausted(self):
        route = hu.resolve_route(["antigravity", "claude", "codex"], self._snaps(), now=NOW)
        self.assertEqual(route["chosen"], "codex")
        self.assertEqual(route["eligible"], ["codex", "claude"])
        self.assertIn("antigravity", route["skipped"])
        self.assertIn("weekly=99%", route["skipped"]["antigravity"])
        self.assertFalse(route["all_exhausted"])

    def test_consults_every_blocking_window_per_harness(self):
        # 5h fine but weekly exhausted -> not eligible; weekly fine but 5h exhausted -> not eligible.
        snaps = {
            "claude": self._snap("claude", used=10.0, weekly=99.0),
            "codex": self._snap("codex", used=99.0, weekly=10.0),
            "antigravity": self._snap("antigravity", used=5.0, weekly=6.0),
        }
        route = hu.resolve_route(["claude", "codex", "antigravity"], snaps, now=NOW)
        self.assertEqual(route["chosen"], "antigravity")
        self.assertEqual(set(route["skipped"]), {"claude", "codex"})

    def test_pin_honored_while_headroom_exists_in_all_windows(self):
        route = hu.resolve_route(["antigravity", "claude", "codex"], self._snaps(), pin="codex", now=NOW)
        self.assertEqual(route["chosen"], "codex")
        self.assertEqual(route["pin"], "codex")
        self.assertFalse(route["pin_bypassed"])

    def test_pin_falls_back_on_window_exhaustion_and_flags_the_bypass(self):
        route = hu.resolve_route(["antigravity", "claude", "codex"], self._snaps(), pin="antigravity", now=NOW)
        self.assertEqual(route["chosen"], "codex")
        self.assertTrue(route["pin_bypassed"])
        self.assertIn("weekly", route["pin_bypass_reason"])

    def test_pin_with_unreadable_snapshot_falls_back_to_readable_harness(self):
        route = hu.resolve_route(["antigravity", "claude", "codex"], self._snaps(), pin="claude", now=NOW)
        self.assertEqual(route["chosen"], "codex")
        self.assertTrue(route["pin_bypassed"])
        self.assertIn("error", route["pin_bypass_reason"])

    def test_pin_outside_candidates_falls_back(self):
        route = hu.resolve_route(["codex"], self._snaps(), pin="antigravity", now=NOW)
        self.assertEqual(route["chosen"], "codex")
        self.assertTrue(route["pin_bypassed"])
        self.assertIn("not an available candidate", route["pin_bypass_reason"])

    def test_unknown_pin_fails_closed_to_auto_with_warning(self):
        route = hu.resolve_route(["codex"], self._snaps(), pin="bogus", now=NOW)
        self.assertEqual(route["chosen"], "codex")
        self.assertIsNone(route["pin"])
        self.assertIn("bogus", route["pin_warning"])
        self.assertIn("auto", route["pin_warning"])

    def test_all_exhausted_reports_no_chosen(self):
        snaps = {"claude": self._snap("claude", used=99.0), "codex": self._snap("codex", weekly=100.0)}
        route = hu.resolve_route(["claude", "codex"], snaps, now=NOW)
        self.assertIsNone(route["chosen"])
        self.assertTrue(route["all_exhausted"])


class AgentReviewPinTest(unittest.TestCase):
    def test_off_values(self):
        for value in (None, "", "false", "FALSE", " False "):
            info = hu.agent_review_pin(value, registered=["claude", "codex"])
            self.assertEqual(info["state"], "off", value)
            self.assertIsNone(info["pin"])
            self.assertFalse(info["pin_unknown"])

    def test_true_is_auto_without_warning(self):
        for value in ("true", "TRUE"):
            info = hu.agent_review_pin(value, registered=["claude", "codex"])
            self.assertEqual(info["state"], "on", value)
            self.assertIsNone(info["pin"])
            self.assertFalse(info["pin_unknown"])
            self.assertIsNone(info["warning"])

    def test_other_non_harness_values_are_auto_with_a_warning(self):
        for value in ("yes", "1"):
            info = hu.agent_review_pin(value, registered=["claude", "codex"])
            self.assertEqual(info["state"], "on", value)
            self.assertIsNone(info["pin"])
            self.assertTrue(info["pin_unknown"])
            self.assertIn(value, info["warning"])

    def test_registered_harness_name_pins_case_insensitively(self):
        info = hu.agent_review_pin("Claude", registered=["claude", "codex"])
        self.assertEqual(info["state"], "on")
        self.assertEqual(info["pin"], "claude")

    def test_unknown_name_fails_closed_to_auto_with_warning(self):
        info = hu.agent_review_pin("bogus", registered=["claude", "codex"])
        self.assertEqual(info["state"], "on")
        self.assertIsNone(info["pin"])
        self.assertTrue(info["pin_unknown"])
        self.assertIn("bogus", info["warning"])

    def test_reads_the_real_providers_registry(self):
        registered = hu.registered_providers()
        self.assertIn("claude", registered)
        self.assertIn("copilot", registered)
        self.assertEqual(hu.agent_review_pin("vibe")["pin"], "vibe")


class HarnessUsageReportTest(unittest.TestCase):
    def test_report_lists_blocking_windows_errors_and_the_route_decision(self):
        future = hu.iso_utc(NOW + timedelta(hours=2))
        snaps = {
            "antigravity": hu.HarnessUsageSnapshot("antigravity", "ok", (
                hu.UsageWindow("a5", "5h", 10.0, window_duration_mins=300, resets_at=future),
                hu.UsageWindow("aw", "weekly", 99.0, window_duration_mins=10080, resets_at=future),
            )),
            "claude": hu.HarnessUsageSnapshot("claude", "error", error="timed out"),
            "codex": hu.HarnessUsageSnapshot("codex", "ok", (
                hu.UsageWindow("x5", "5h", 40.0, window_duration_mins=300, resets_at=future),
            )),
        }
        report = hu.build_report(snaps, providers=["antigravity", "claude", "codex"], pin="antigravity", now=NOW)
        self.assertEqual(report["chosen"], "codex")
        self.assertTrue(report["pin_bypassed"])
        rendered = hu.render_report(report)
        self.assertIn("weekly: 99% used", rendered)
        self.assertIn("resets", rendered)
        self.assertIn("error: timed out", rendered)
        self.assertIn("Route decision: codex (pin bypassed)", rendered)
        payload = json.dumps(report)
        self.assertIn('"blocking_windows"', payload)

    def test_main_report_no_probe_json(self):
        import contextlib
        import io

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = hu.main(["--report", "--no-probe", "--json", "--providers", "claude,codex"])
        self.assertEqual(rc, 0)
        payload = json.loads(out.getvalue())
        self.assertIn("chosen", payload)
        self.assertIn("providers", payload)

    def test_main_warns_on_unknown_pin_from_env(self):
        import contextlib
        import io

        out, err = io.StringIO(), io.StringIO()
        with patch_env("AGENT_REVIEW", "bogus"), contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            hu.main(["--report", "--no-probe", "--providers", "claude"])
        self.assertIn("not a registered harness", err.getvalue())


class _PatchEnv:
    def __init__(self, key: str, value: str | None):
        self.key, self.value = key, value

    def __enter__(self):
        self.old = os.environ.get(self.key)
        if self.value is None:
            os.environ.pop(self.key, None)
        else:
            os.environ[self.key] = self.value

    def __exit__(self, *exc):
        if self.old is None:
            os.environ.pop(self.key, None)
        else:
            os.environ[self.key] = self.old


def patch_env(key: str, value: str | None) -> _PatchEnv:
    return _PatchEnv(key, value)


if __name__ == "__main__":
    unittest.main()
