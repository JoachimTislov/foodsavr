#!/usr/bin/env python3
"""Copy the channel design page and a static Widgetbook build into Hosting output.

The release Flutter app stays `lib/main.dart`. Widgetbook is built separately
with `-t tool/widgetbook/main.dart` and served from `/widgetbook/`. The design
page, map, and target renders are served from `/design/`, with the frozen legacy
UI snapshot under `/design/legacy/`.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHANNELS = ("develop", "daily", "weekly", "stable")
# String literal kept in tool/widgetbook/main.dart so dart2js minify cannot hide a leak.
WIDGETBOOK_MARKER = "foodsavr.widgetbook.bundle"


def resolve_channel(environ: dict[str, str] | None = None) -> str:
    env = environ if environ is not None else os.environ
    for key in ("RELEASE_CHANNEL", "WIDGETBOOK_CHANNEL", "CHANNEL"):
        value = (env.get(key) or "").strip().lower()
        if value in CHANNELS:
            return value
    branch = (env.get("BRANCH") or env.get("GITHUB_REF_NAME") or "").strip().lower()
    if branch in CHANNELS:
        return branch
    return "develop"


def assemble_channel_design(
    build_web: Path,
    *,
    root: Path | None = None,
    channel: str | None = None,
    sha: str = "",
    build_widgetbook: bool = True,
) -> None:
    """Attach `/design/` and `/widgetbook/` to an existing release web build."""
    repo = root or ROOT
    entrypoint = repo / "tool/widgetbook/main.dart"
    design_index = repo / "design/index.html"
    missing = [
        path.relative_to(repo).as_posix()
        for path in (entrypoint, design_index)
        if not path.is_file()
    ]
    if missing:
        # cmd_build unit tests use a fake ROOT with neither file. A real Hosting
        # checkout must ship both surfaces.
        if repo.resolve() == ROOT.resolve():
            raise SystemExit(
                "channel design assemble is missing " + ", ".join(missing)
            )
        return
    channel_name = channel or resolve_channel()
    _copy_design_surface(repo, build_web, channel_name, sha)
    if build_widgetbook:
        _build_widgetbook(repo, channel_name, sha)
        _install_widgetbook(repo, build_web, channel_name, sha)
    _assert_release_bundle_excludes_widgetbook(build_web)


def _copy_design_surface(repo: Path, build_web: Path, channel: str, sha: str) -> None:
    destination = build_web / "design"
    if destination.exists():
        shutil.rmtree(destination)
    destination.mkdir(parents=True)
    for name in ("index.html", "map.html", "map.json"):
        source = repo / "design" / name
        if source.is_file():
            shutil.copy2(source, destination / name)
    renders = repo / "design" / "renders"
    if renders.is_dir():
        shutil.copytree(renders, destination / "renders")
    legacy = repo / "design" / "legacy"
    if legacy.is_dir():
        shutil.copytree(legacy, destination / "legacy")
    _write_channel_json(destination / "channel.json", channel, sha)


def _build_widgetbook(repo: Path, channel: str, sha: str) -> None:
    output = repo / "build/widgetbook"
    if output.exists():
        shutil.rmtree(output)
    command = [
        "flutter",
        "build",
        "web",
        "--release",
        "--pwa-strategy=none",
        "--base-href",
        "/widgetbook/",
        "-t",
        "tool/widgetbook/main.dart",
        "--output",
        str(output),
        f"--dart-define=WIDGETBOOK_CHANNEL={channel}",
        f"--dart-define=WIDGETBOOK_SHA={sha}",
    ]
    subprocess.run(command, cwd=repo, check=True)


def _install_widgetbook(repo: Path, build_web: Path, channel: str, sha: str) -> None:
    source = repo / "build/widgetbook"
    if not (source / "index.html").is_file():
        raise SystemExit("static Widgetbook build is missing build/widgetbook/index.html")
    destination = build_web / "widgetbook"
    if destination.exists():
        shutil.rmtree(destination)
    shutil.copytree(source, destination)
    _write_channel_json(destination / "channel.json", channel, sha)


def _write_channel_json(path: Path, channel: str, sha: str) -> None:
    path.write_text(
        json.dumps(
            {
                "channel": channel,
                "sha": sha,
                "widgetbook": "/widgetbook/",
                "design": "/design/",
                "legacy": "/design/legacy/",
            }
        )
        + "\n",
        encoding="utf-8",
    )


def _assert_release_bundle_excludes_widgetbook(build_web: Path) -> None:
    bundle = build_web / "main.dart.js"
    if not bundle.is_file():
        return
    text = bundle.read_text(encoding="utf-8", errors="ignore")
    if WIDGETBOOK_MARKER in text:
        raise SystemExit("release app bundle contains Widgetbook")
