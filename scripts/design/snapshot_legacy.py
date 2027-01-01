#!/usr/bin/env python3
"""Capture a browsable snapshot of the current legacy UI under `design/legacy/`.

Builds the headless snapshot harness (`tool/design_snapshot/main.dart`) for web,
serves it locally, and screenshots every legacy screen with headless Chrome at
the Compact (390), Medium (768) and Expanded (1280) breakpoints, plus dark
theme samples. Emits `design/legacy/screens/*.png`, `design/legacy/manifest.json`
and a self-contained `design/legacy/index.html` gallery.

Run from the repo root before target-design PRs overwrite legacy screens:

    python3 scripts/design/snapshot_legacy.py                # full capture
    python3 scripts/design/snapshot_legacy.py --skip-build   # reuse build/design_snapshot

Requires: flutter, google-chrome-stable (or --chrome PATH), python3 stdlib only.
"""

from __future__ import annotations

import argparse
import functools
import http.server
import json
import shutil
import socketserver
import subprocess
import sys
import threading
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HARNESS_ENTRYPOINT = "tool/design_snapshot/main.dart"
DEFAULT_OUTPUT = ROOT / "design" / "legacy"
DEFAULT_BUILD = ROOT / "build" / "design_snapshot"

# screen id -> human label. Ids must match `snapshotScreens` in the harness.
SCREENS: list[tuple[str, str]] = [
    ("dashboard", "Dashboard"),
    ("shell", "Shell / Navigation Rail"),
    ("inventory", "Inventory"),
    ("inventory-detail", "Inventory Detail"),
    ("shopping-list", "Shopping List"),
    ("expiry", "Expiry"),
    ("activity", "Activity"),
    ("settings", "Settings"),
    ("product-detail", "Product Detail"),
    ("product-form", "Product Form"),
    ("import-modal", "Import / Modals"),
]

# viewport id -> (width, height, device scale factor for crisp PNGs).
VIEWPORTS: list[tuple[str, int, int, str]] = [
    ("compact", 390, 844, "2"),
    ("medium", 768, 1024, "2"),
    ("expanded", 1280, 800, "1"),
]

# Dark samples are captured at compact and expanded only.
DARK_VIEWPORTS = {"compact", "expanded"}

# Valued flags use the `--flag=value` form: in new headless mode a separate
# value argument is treated as an extra navigation target and Chrome exits 13.
CHROME_FLAGS = [
    "--headless=new",
    "--no-sandbox",
    "--disable-gpu",
    "--disable-dev-shm-usage",
    # CanvasKit needs WebGL; newer Chrome requires explicitly opting in to the
    # software (SwiftShader) fallback in headless environments.
    "--enable-unsafe-swiftshader",
    "--hide-scrollbars",
    "--run-all-compositor-stages-before-draw",
    "--virtual-time-budget=30000",
]


def git_sha(rev: str) -> str:
    return subprocess.run(
        ["git", "rev-parse", rev], cwd=ROOT, capture_output=True, text=True, check=True
    ).stdout.strip()


def build_harness(build_dir: Path) -> None:
    subprocess.run(["flutter", "pub", "get"], cwd=ROOT, check=True)
    if build_dir.exists():
        shutil.rmtree(build_dir)
    subprocess.run(
        [
            "flutter", "build", "web", "--release",
            "--pwa-strategy=none",
            "--base-href", "/",
            "-t", HARNESS_ENTRYPOINT,
            "--output", str(build_dir),
        ],
        cwd=ROOT,
        check=True,
    )


def serve(build_dir: Path, port: int) -> socketserver.TCPServer:
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(build_dir))
    server = socketserver.TCPServer(("127.0.0.1", port), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def capture_shot(chrome: str, url: str, out: Path, width: int, height: int, dsf: str) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    command = [
        chrome, *CHROME_FLAGS,
        f"--force-device-scale-factor={dsf}",
        f"--window-size={width},{height}",
        f"--screenshot={out}",
        url,
    ]
    subprocess.run(command, check=True, capture_output=True, timeout=120)
    if not out.is_file() or out.stat().st_size < 10_000:
        raise SystemExit(f"screenshot looks empty or missing: {out}")


GALLERY_TEMPLATE = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>FoodSavr legacy UI snapshot</title>
  <style>
    :root {
      color-scheme: light dark;
      --bg: #f6f8fa; --card: #ffffff; --text: #0f172a; --muted: #475569;
      --accent: #00687b; --border: #d0d7de;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #0b1116; --card: #151f2b; --text: #e2e8f0; --muted: #94a3b8;
        --accent: #4dd0e8; --border: #263545;
      }
    }
    body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      background: var(--bg); color: var(--text); }
    main { max-width: 1200px; margin: 0 auto; padding: 32px 20px 64px; }
    h1 { margin: 0 0 8px; font-size: 26px; }
    p { color: var(--muted); line-height: 1.5; }
    .meta { display: flex; gap: 10px; flex-wrap: wrap; margin: 16px 0 8px; font-size: 13px; }
    .meta span, .meta a { background: var(--card); border: 1px solid var(--border);
      border-radius: 999px; padding: 4px 10px; color: var(--accent); text-decoration: none; }
    section { margin-top: 36px; }
    section h2 { font-size: 19px; margin: 0 0 4px; }
    section .src { font-size: 12px; color: var(--muted); margin: 0 0 14px; }
    .grid { display: grid; gap: 16px; grid-template-columns: repeat(auto-fill, minmax(300px, 1fr)); }
    figure { margin: 0; background: var(--card); border: 1px solid var(--border); border-radius: 12px;
      padding: 10px; }
    figure img { display: block; width: 100%; height: auto; border-radius: 8px;
      border: 1px solid var(--border); background: #fff; }
    figcaption { font-size: 12px; color: var(--muted); padding-top: 8px; }
  </style>
</head>
<body>
  <main>
    <h1>FoodSavr legacy UI snapshot</h1>
    <p>Rendered from the live Flutter legacy screens at the source commit below, captured before
      target-design PRs overwrite them. Compare side-by-side with the current target renders in the
      <a href="../map.html">design map</a> or the <a href="../index.html">design channel page</a>.</p>
    <div class="meta" id="meta"></div>
    <div id="screens"></div>
  </main>
  <script id="snapshot-data" type="application/json">__MANIFEST__</script>
  <script>
    const manifest = JSON.parse(document.getElementById('snapshot-data').textContent);
    const meta = document.getElementById('meta');
    const shortSha = manifest.sourceCommit.slice(0, 10);
    meta.innerHTML = ''
      + '<span>source commit: ' + shortSha + '</span>'
      + '<span>captured: ' + manifest.capturedAt.slice(0, 19).replace('T', ' ') + ' UTC</span>'
      + '<span>' + manifest.screens.length + ' screens · ' + manifest.shotCount + ' renders</span>'
      + '<a href="manifest.json">manifest.json</a>'
      + '<a href="../map.html">target design map</a>';
    const host = document.getElementById('screens');
    for (const screen of manifest.screens) {
      const section = document.createElement('section');
      const h = document.createElement('h2');
      h.textContent = screen.label;
      const src = document.createElement('p');
      src.className = 'src';
      src.textContent = screen.source;
      const grid = document.createElement('div');
      grid.className = 'grid';
      for (const shot of screen.shots) {
        const fig = document.createElement('figure');
        const img = document.createElement('img');
        img.src = shot.file;
        img.alt = screen.label + ' — ' + shot.viewport + (shot.theme === 'dark' ? ' dark' : ' light');
        img.loading = 'lazy';
        img.width = shot.pixelWidth;
        img.height = shot.pixelHeight;
        const cap = document.createElement('figcaption');
        cap.textContent = shot.viewport + ' (' + shot.width + '×' + shot.height + ') · ' + shot.theme
          + ' · ' + (shot.bytes / 1024).toFixed(0) + ' KB';
        fig.append(img, cap);
        grid.appendChild(fig);
      }
      section.append(h, src, grid);
      host.appendChild(section);
    }
  </script>
</body>
</html>
"""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--build-dir", type=Path, default=DEFAULT_BUILD)
    parser.add_argument("--chrome", default=shutil.which("google-chrome-stable") or "google-chrome-stable")
    parser.add_argument("--port", type=int, default=8931)
    parser.add_argument("--skip-build", action="store_true", help="reuse an existing --build-dir")
    args = parser.parse_args()

    if not args.skip_build:
        print("building snapshot harness (flutter build web --release)...", flush=True)
        build_harness(args.build_dir)
    if not (args.build_dir / "index.html").is_file():
        raise SystemExit(f"missing {args.build_dir}/index.html — run without --skip-build")

    server = serve(args.build_dir, args.port)
    base = f"http://127.0.0.1:{args.port}/"
    screens_dir = args.output / "screens"
    screens_dir.mkdir(parents=True, exist_ok=True)

    manifest = {
        "schema": "foodsavr-design-legacy-snapshot/1",
        "sourceCommit": git_sha("HEAD"),
        "baseline": git_sha("origin/develop"),
        "capturedAt": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        "generator": "scripts/design/snapshot_legacy.py via tool/design_snapshot/main.dart + headless Chrome",
        "viewports": [
            {"id": vid, "width": w, "height": h, "scaleFactor": float(dsf)}
            for vid, w, h, dsf in VIEWPORTS
        ],
        "screens": [],
        "shotCount": 0,
    }

    shot_count = 0
    try:
        for screen_id, label in SCREENS:
            entry = {
                "id": screen_id,
                "label": label,
                "source": f"tool/design_snapshot/main.dart → {screen_id}",
                "shots": [],
            }
            for vid, w, h, dsf in VIEWPORTS:
                themes = ["light"] + (["dark"] if vid in DARK_VIEWPORTS else [])
                for theme in themes:
                    name = f"{screen_id}-{vid}" + ("-dark" if theme == "dark" else "") + ".png"
                    out = screens_dir / name
                    url = f"{base}?screen={screen_id}&theme={theme}"
                    print(f"capturing {name} ...", flush=True)
                    capture_shot(args.chrome, url, out, w, h, dsf)
                    entry["shots"].append({
                        "file": f"screens/{name}",
                        "viewport": vid,
                        "theme": theme,
                        "width": w,
                        "height": h,
                        "pixelWidth": int(w * float(dsf)),
                        "pixelHeight": int(h * float(dsf)),
                        "bytes": out.stat().st_size,
                    })
                    shot_count += 1
            manifest["screens"].append(entry)
    finally:
        server.shutdown()

    manifest["shotCount"] = shot_count
    (args.output / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )
    (args.output / "index.html").write_text(
        GALLERY_TEMPLATE.replace("__MANIFEST__", json.dumps(manifest)), encoding="utf-8"
    )

    total = sum(s.stat().st_size for s in screens_dir.glob("*.png"))
    print(f"done: {shot_count} renders, {total / 1024 / 1024:.1f} MB total -> {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
