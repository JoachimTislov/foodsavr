#!/usr/bin/env python3
"""Post a sanitized CI lifecycle event to the optional T3 Code wakeup webhook (#1179, #256).

Fork-safe by design (ADR 0008): when T3_WAKEUP_WEBHOOK_URL is unset or empty the script
is a no-op that exits 0 without any network call, so forks and secret-less
pull_request_target runs never fail. The webhook URL embeds the hook secret, so it is
never printed, logged, or embedded in an exception message; diagnostics only ever use a
redacted scheme+host form.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone
from typing import Any
from urllib.parse import urlsplit

WEBHOOK_ENV = "T3_WAKEUP_WEBHOOK_URL"
# Explicit non-default User-Agent: relay.t3.codes sits behind Cloudflare, which rejects
# Python's default "Python-urllib/..." agent with HTTP 403/1010.
USER_AGENT = "foodsavr-ci-t3-wakeup/1.0"
DEFAULT_TIMEOUT = 10.0


def redact(url: str) -> str:
    """Scheme+host only; never the path or query, which carry the hook secret."""
    try:
        parts = urlsplit(url)
    except ValueError:
        return "<redacted>"
    if parts.scheme and parts.netloc:
        return f"{parts.scheme}://{parts.netloc}/..."
    return "<redacted>"


def _scrub(text: str, url: str) -> str:
    """Remove any occurrence of the full webhook URL (and its path/query) from text."""
    cleaned = text.replace(url, redact(url))
    try:
        parts = urlsplit(url)
    except ValueError:
        return cleaned
    for fragment in (f"{parts.path}?{parts.query}" if parts.query else parts.path, parts.query):
        if fragment and len(fragment) > 1:
            cleaned = cleaned.replace(fragment, "<redacted>")
    return cleaned


def validate_url(url: str) -> None:
    """HTTPS-only with a non-empty hostname; rejects http://, file://, whitespace, etc."""
    if not url or any(ch.isspace() for ch in url):
        raise ValueError("webhook URL must be a non-empty HTTPS URL without whitespace")
    try:
        parts = urlsplit(url)
    except ValueError as exc:
        raise ValueError(f"webhook URL is not parseable ({exc})") from None
    if parts.scheme != "https" or not parts.hostname:
        raise ValueError(f"webhook URL must be https:// with a hostname (got {redact(url)})")


def build_payload(args: argparse.Namespace, now: datetime | None = None) -> dict[str, Any]:
    """Sanitized JSON event; optional fields are omitted when empty."""
    repo = (args.repo or "").strip()
    run_id = str(args.run_id or "").strip()
    server = os.environ.get("GITHUB_SERVER_URL", "https://github.com").rstrip("/")
    moment = now or datetime.now(timezone.utc)
    payload: dict[str, Any] = {
        "source": "github-actions",
        "event": args.event,
        "repository": repo,
        "run_id": run_id,
        "run_url": f"{server}/{repo}/actions/runs/{run_id}" if repo and run_id else "",
        "timestamp": moment.astimezone(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z"),
    }
    pr = args.pr
    if isinstance(pr, str):
        pr = pr.strip()
    if pr not in (None, ""):
        payload["pr"] = int(pr) if isinstance(pr, str) and pr.isdigit() else pr
    issue = getattr(args, "issue", None)
    if isinstance(issue, str):
        issue = issue.strip()
    if issue not in (None, ""):
        payload["issue"] = int(issue) if isinstance(issue, str) and issue.isdigit() else issue
    head_sha = (args.head_sha or "").strip() if isinstance(args.head_sha, str) else args.head_sha
    if head_sha:
        payload["head_sha"] = head_sha
    status = (args.status or "").strip() if isinstance(args.status, str) else args.status
    if status:
        payload["status"] = status
    return payload


def post(url: str, payload: dict[str, Any], timeout: float) -> int:
    """POST the JSON payload; returns the HTTP status code on a 2xx response."""
    body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
    request = urllib.request.Request(
        url,
        data=body,
        method="POST",
        headers={"Content-Type": "application/json", "User-Agent": USER_AGENT},
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.status


def _fail(message: str, soft_fail: bool) -> int:
    if soft_fail:
        print(f"::warning::t3-wakeup: {message}", file=sys.stderr)
        return 0
    print(f"t3-wakeup: error: {message}", file=sys.stderr)
    return 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--event", required=True, help="Lifecycle event name (e.g. merge-gate, agent-review, agent-implement)")
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", ""), help="owner/repo (default: $GITHUB_REPOSITORY)")
    parser.add_argument("--pr", default=None, help="Optional pull request number")
    parser.add_argument("--issue", default=None, help="Optional issue number")
    parser.add_argument("--head-sha", dest="head_sha", default=None, help="Optional head commit SHA")
    parser.add_argument("--status", default=None, help="Optional outcome status (e.g. success, failure)")
    parser.add_argument("--run-id", default=os.environ.get("GITHUB_RUN_ID", ""), help="Workflow run id (default: $GITHUB_RUN_ID)")
    parser.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT, help="HTTP timeout in seconds (default: 10)")
    parser.add_argument(
        "--soft-fail",
        action="store_true",
        help="Log a sanitized warning to stderr and exit 0 on HTTP/network/validation failure",
    )
    args = parser.parse_args(argv)

    url = os.environ.get(WEBHOOK_ENV, "").strip()
    if not url:
        print(f"t3-wakeup: skipped ({WEBHOOK_ENV} not configured)")
        return 0

    try:
        validate_url(url)
    except ValueError as exc:
        return _fail(f"invalid webhook URL: {exc}", args.soft_fail)

    payload = build_payload(args)
    try:
        code = post(url, payload, args.timeout)
    except urllib.error.HTTPError as exc:
        return _fail(f"POST failed with HTTP {exc.code} ({redact(url)})", args.soft_fail)
    except (urllib.error.URLError, OSError, ValueError) as exc:
        reason = getattr(exc, "reason", exc)
        return _fail(f"POST failed: {_scrub(str(reason), url)} ({redact(url)})", args.soft_fail)

    print(f"t3-wakeup: posted event '{args.event}' (HTTP {code})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
