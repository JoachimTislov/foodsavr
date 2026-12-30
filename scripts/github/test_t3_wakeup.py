#!/usr/bin/env python3
"""Tests for scripts/github/t3_wakeup.py (fork-safe T3 Code wakeup webhook, #1179)."""

from __future__ import annotations

import io
import json
import os
import sys
import unittest
import urllib.error
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))

import t3_wakeup  # noqa: E402

WEBHOOK = "https://relay.t3.codes/hooks/sekret-path?token=abc123"
SECRET_FRAGMENTS = ("sekret-path", "abc123", WEBHOOK)


class FakeResponse:
    def __init__(self, status: int = 200) -> None:
        self.status = status

    def __enter__(self) -> "FakeResponse":
        return self

    def __exit__(self, *args: object) -> bool:
        return False


def run_main(argv: list[str], env: dict[str, str]) -> tuple[int, str, str, list]:
    """Run t3_wakeup.main with a patched environment and a mocked urlopen."""
    stdout, stderr = io.StringIO(), io.StringIO()
    calls: list = []

    def fake_urlopen(request: object, timeout: float = 0) -> FakeResponse:
        calls.append((request, timeout))
        return FakeResponse(200)

    clean_env = {k: v for k, v in os.environ.items() if k != t3_wakeup.WEBHOOK_ENV}
    with (
        patch.dict(os.environ, {**clean_env, **env}),
        patch.object(urllib.request, "urlopen", side_effect=fake_urlopen),
        redirect_stdout(stdout),
        redirect_stderr(stderr),
    ):
        rc = t3_wakeup.main(argv)
    return rc, stdout.getvalue(), stderr.getvalue(), calls


class NoopTest(unittest.TestCase):
    def test_unset_env_exits_0_without_http(self):
        stdout = io.StringIO()
        clean_env = {k: v for k, v in os.environ.items() if k != t3_wakeup.WEBHOOK_ENV}
        with (
            patch.dict(os.environ, clean_env),
            patch.object(urllib.request, "urlopen") as mocked,
            redirect_stdout(stdout),
        ):
            rc = t3_wakeup.main(["--event", "merge-gate"])
        self.assertEqual(rc, 0)
        mocked.assert_not_called()
        self.assertIn("skipped", stdout.getvalue())

    def test_empty_env_exits_0_without_http(self):
        rc, stdout, stderr, calls = run_main(
            ["--event", "agent-review"], {t3_wakeup.WEBHOOK_ENV: "   "}
        )
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [])
        self.assertIn("skipped", stdout)


class ValidationTest(unittest.TestCase):
    def assert_rejected(self, url: str, soft_fail: bool, expected_rc: int) -> tuple[str, str]:
        argv = ["--event", "merge-gate", "--soft-fail"] if soft_fail else ["--event", "merge-gate"]
        rc, stdout, stderr, calls = run_main(argv, {t3_wakeup.WEBHOOK_ENV: url})
        self.assertEqual(rc, expected_rc)
        self.assertEqual(calls, [], "rejected URL must never reach the network")
        for fragment in (url, urlsplit_path(url)):
            if fragment:
                self.assertNotIn(fragment, stdout)
                self.assertNotIn(fragment, stderr)
        return stdout, stderr

    def test_http_url_rejected(self):
        self.assert_rejected("http://relay.t3.codes/hooks/sekret-path?token=abc123", False, 1)

    def test_http_url_soft_fail_exits_0(self):
        stdout, stderr = self.assert_rejected(
            "http://relay.t3.codes/hooks/sekret-path?token=abc123", True, 0
        )
        self.assertIn("::warning::", stderr)
        for fragment in SECRET_FRAGMENTS:
            self.assertNotIn(fragment, stdout + stderr)

    def test_file_scheme_rejected(self):
        self.assert_rejected("file:///etc/passwd", False, 1)

    def test_whitespace_url_rejected(self):
        self.assert_rejected("https://relay.t3.codes/hooks/sekret path", False, 1)

    def test_missing_hostname_rejected(self):
        self.assert_rejected("https:///hooks/sekret-path", False, 1)

    def test_redaction_is_scheme_plus_host_only(self):
        self.assertEqual(t3_wakeup.redact(WEBHOOK), "https://relay.t3.codes/...")
        self.assertEqual(t3_wakeup.redact("not a url"), "<redacted>")


def urlsplit_path(url: str) -> str:
    from urllib.parse import urlsplit

    parts = urlsplit(url)
    return f"{parts.path}?{parts.query}" if parts.query else parts.path


class HappyPathTest(unittest.TestCase):
    def test_post_sends_sanitized_json_with_custom_user_agent(self):
        rc, stdout, stderr, calls = run_main(
            [
                "--event", "agent-review",
                "--repo", "acme/foodsavr",
                "--pr", "1179",
                "--head-sha", "0123456789abcdef",
                "--status", "success",
                "--run-id", "424242",
            ],
            {t3_wakeup.WEBHOOK_ENV: WEBHOOK, "GITHUB_SERVER_URL": "https://github.com"},
        )
        self.assertEqual(rc, 0)
        self.assertEqual(len(calls), 1)
        request, timeout = calls[0]
        self.assertEqual(timeout, 10.0)
        self.assertEqual(request.full_url, WEBHOOK)
        self.assertEqual(request.get_method(), "POST")
        headers = {key.lower(): value for key, value in request.header_items()}
        self.assertEqual(headers["content-type"], "application/json")
        self.assertEqual(headers["user-agent"], t3_wakeup.USER_AGENT)
        self.assertNotIn("python-urllib", headers["user-agent"].lower())
        payload = json.loads(request.data.decode("utf-8"))
        self.assertEqual(
            payload,
            {
                "source": "github-actions",
                "event": "agent-review",
                "repository": "acme/foodsavr",
                "pr": 1179,
                "head_sha": "0123456789abcdef",
                "status": "success",
                "run_id": "424242",
                "run_url": "https://github.com/acme/foodsavr/actions/runs/424242",
                "timestamp": payload["timestamp"],
            },
        )
        self.assertRegex(payload["timestamp"], r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")
        self.assertIn("HTTP 200", stdout)
        for fragment in SECRET_FRAGMENTS:
            self.assertNotIn(fragment, stdout + stderr)

    def test_optional_fields_omitted_when_empty(self):
        rc, _, _, calls = run_main(
            ["--event", "merge-gate", "--repo", "acme/foodsavr"],
            {t3_wakeup.WEBHOOK_ENV: WEBHOOK},
        )
        self.assertEqual(rc, 0)
        payload = json.loads(calls[0][0].data.decode("utf-8"))
        self.assertNotIn("pr", payload)
        self.assertNotIn("issue", payload)
        self.assertNotIn("head_sha", payload)
        self.assertNotIn("status", payload)
        self.assertEqual(payload["event"], "merge-gate")

    def test_issue_field_serialized_separately_from_pr(self):
        rc, _, _, calls = run_main(
            ["--event", "agent-implement", "--repo", "acme/foodsavr", "--issue", "456", "--status", "succeeded"],
            {t3_wakeup.WEBHOOK_ENV: WEBHOOK},
        )
        self.assertEqual(rc, 0)
        payload = json.loads(calls[0][0].data.decode("utf-8"))
        self.assertEqual(payload["issue"], 456)
        self.assertNotIn("pr", payload)
        self.assertEqual(payload["status"], "succeeded")

    def test_custom_timeout_is_bounded(self):
        rc, _, _, calls = run_main(
            ["--event", "merge-gate", "--timeout", "2.5"],
            {t3_wakeup.WEBHOOK_ENV: WEBHOOK},
        )
        self.assertEqual(rc, 0)
        self.assertEqual(calls[0][1], 2.5)

    def test_build_payload_timestamp_is_deterministic_when_injected(self):
        args = t3_wakeup.argparse.Namespace(
            event="merge-gate", repo="a/b", pr=None, head_sha=None,
            status=None, run_id="7",
        )
        payload = t3_wakeup.build_payload(args, now=datetime(2026, 12, 30, 20, 0, 0, tzinfo=timezone.utc))
        self.assertEqual(payload["timestamp"], "2026-12-30T20:00:00Z")
        self.assertEqual(payload["run_url"], "https://github.com/a/b/actions/runs/7")


class FailureTest(unittest.TestCase):
    def run_failure(self, exc: Exception, soft_fail: bool) -> tuple[int, str, str]:
        argv = ["--event", "merge-gate", "--repo", "acme/foodsavr"]
        if soft_fail:
            argv.append("--soft-fail")
        stdout, stderr = io.StringIO(), io.StringIO()
        clean_env = {k: v for k, v in os.environ.items() if k != t3_wakeup.WEBHOOK_ENV}
        with (
            patch.dict(os.environ, {**clean_env, t3_wakeup.WEBHOOK_ENV: WEBHOOK}),
            patch.object(urllib.request, "urlopen", side_effect=exc),
            redirect_stdout(stdout),
            redirect_stderr(stderr),
        ):
            rc = t3_wakeup.main(argv)
        return rc, stdout.getvalue(), stderr.getvalue()

    def assert_failure(self, exc: Exception) -> None:
        rc, stdout, stderr = self.run_failure(exc, soft_fail=False)
        self.assertEqual(rc, 1)
        self.assertEqual(stdout, "")
        for fragment in SECRET_FRAGMENTS:
            self.assertNotIn(fragment, stderr)
        rc, stdout, stderr = self.run_failure(exc, soft_fail=True)
        self.assertEqual(rc, 0)
        self.assertIn("::warning::", stderr)
        for fragment in SECRET_FRAGMENTS:
            self.assertNotIn(fragment, stdout + stderr)

    def test_http_error_status(self):
        self.assert_failure(
            urllib.error.HTTPError(WEBHOOK, 500, "Internal Server Error", {}, io.BytesIO(b""))
        )

    def test_url_error(self):
        self.assert_failure(urllib.error.URLError("connection refused"))

    def test_timeout(self):
        self.assert_failure(TimeoutError("timed out"))

    def test_error_reason_containing_url_is_scrubbed(self):
        exc = urllib.error.URLError(f"dial failed for {WEBHOOK}")
        rc, stdout, stderr = self.run_failure(exc, soft_fail=False)
        self.assertEqual(rc, 1)
        for fragment in SECRET_FRAGMENTS:
            self.assertNotIn(fragment, stdout + stderr)
        self.assertIn("https://relay.t3.codes/...", stderr)


if __name__ == "__main__":
    unittest.main()
