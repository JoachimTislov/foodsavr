#!/usr/bin/env python3
"""Publish feature-module Remote Config parameters to one Firebase project.

  publish_remote_config.py plan  --env ENV [--project P]
  publish_remote_config.py apply --env ENV [--project P]

Adds missing `module_*` parameters from deploy/remote-config/<env>.json.
Existing live values stay, so a console kill switch is not reset by a later
publish. Owner-run (ADR 0003); agents do not apply it.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[2]
REMOTE_CONFIG = "https://firebaseremoteconfig.googleapis.com/v1/projects/{project}/remoteConfig"
TEMPLATES = {
    "test": ROOT / "deploy/remote-config/test.json",
    "production": ROOT / "deploy/remote-config/production.json",
}


class ApiError(Exception):
    pass


def token() -> str:
    if os.environ.get("GOOGLE_OAUTH_ACCESS_TOKEN"):
        return os.environ["GOOGLE_OAUTH_ACCESS_TOKEN"]
    account = os.environ.get("GCLOUD_ACCOUNT")
    result = subprocess.run(
        ["gcloud", *([f"--account={account}"] if account else []), "auth", "print-access-token"],
        capture_output=True,
        text=True,
        timeout=30,
    )
    if result.returncode or not result.stdout.strip():
        raise ApiError("gcloud is not signed in; run gcloud auth login.")
    return result.stdout.strip()


def project_for(env: str) -> str:
    deploy = ROOT / "packages/foodsavr_deploy"
    fetched = subprocess.run(
        ["dart", "pub", "get"],
        cwd=deploy,
        capture_output=True,
        text=True,
        timeout=120,
    )
    if fetched.returncode:
        raise ApiError(fetched.stderr.strip() or "Could not fetch deploy packages.")
    result = subprocess.run(
        [
            "dart",
            "run",
            "bin/levels.dart",
            "env",
            "--env",
            env,
            "--format",
            "dotenv",
        ],
        cwd=deploy,
        capture_output=True,
        text=True,
        timeout=60,
    )
    if result.returncode:
        raise ApiError(result.stderr.strip() or f"Could not resolve project for {env}.")
    for line in result.stdout.splitlines():
        if line.startswith("PROJECT_ID="):
            return line.split("=", 1)[1].strip().strip("'")
    raise ApiError(f"Environment {env} has no provisioned Firebase project.")


def load_template(env: str) -> dict[str, Any]:
    path = TEMPLATES.get(env)
    if path is None:
        raise ApiError(f"Unknown environment {env}; use test or production.")
    if not path.is_file():
        raise ApiError(f"Missing template {path.relative_to(ROOT)}.")
    return json.loads(path.read_text())


def live_parameter_keys(live: dict[str, Any]) -> set[str]:
    """Top-level and grouped parameter names already on the live template."""
    keys = set((live.get("parameters") or {}).keys())
    for group in (live.get("parameterGroups") or {}).values():
        keys.update((group.get("parameters") or {}).keys())
    return keys


def merge_parameters(
    live: dict[str, Any], desired: dict[str, Any]
) -> tuple[dict[str, Any], list[str]]:
    """Return the live template with missing catalog keys added."""
    parameters = dict(live.get("parameters") or {})
    present = live_parameter_keys(live)
    added: list[str] = []
    for key, spec in (desired.get("parameters") or {}).items():
        if key not in present:
            parameters[key] = spec
            added.append(key)
    merged = dict(live)
    merged["parameters"] = parameters
    return merged, added


def request(method: str, url: str, body: dict[str, Any] | None = None, etag: str | None = None):
    headers = {
        "Authorization": f"Bearer {token()}",
        "Accept": "application/json",
    }
    data = None
    if body is not None:
        headers["Content-Type"] = "application/json; UTF-8"
        data = json.dumps(body).encode()
    if etag:
        headers["If-Match"] = etag
    req = Request(url, data=data, headers=headers, method=method)
    try:
        with urlopen(req, timeout=30) as response:
            payload = response.read().decode()
            return json.loads(payload) if payload else {}, response.headers.get("ETag")
    except HTTPError as error:
        detail = error.read().decode()
        raise ApiError(f"{method} {url} failed: {error.code} {detail}") from error
    except URLError as error:
        raise ApiError(f"{method} {url} failed: {error.reason}") from error


def fetch_live(project: str) -> tuple[dict[str, Any], str | None]:
    return request("GET", REMOTE_CONFIG.format(project=project))


def publish(project: str, template: dict[str, Any], etag: str | None) -> None:
    if not etag:
        raise ApiError(
            "Remote Config GET returned no ETag; refusing to publish."
        )
    request("PUT", REMOTE_CONFIG.format(project=project), template, etag)


def run(action: str, env: str, project: str | None) -> int:
    desired = load_template(env)
    project = project or project_for(env)
    live, etag = fetch_live(project)
    merged, added = merge_parameters(live, desired)
    if not added:
        print(f"{project}: Remote Config already has every catalog module key.")
        return 0
    print(f"{project}: add {', '.join(added)}")
    if action == "plan":
        return 0
    publish(project, merged, etag)
    print(f"{project}: published {len(added)} missing module key(s).")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("plan", "apply"))
    parser.add_argument("--env", required=True, choices=sorted(TEMPLATES))
    parser.add_argument("--project")
    args = parser.parse_args(argv)
    try:
        return run(args.action, args.env, args.project)
    except ApiError as error:
        print(error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
