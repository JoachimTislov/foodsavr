"""Fast E2E entry points under `./foodsavr e2e` (issue #696).

Two entry points:

  - `./foodsavr e2e app ...` — plain-syntax app CLI: start/stop/status/seed the
    E2E app environment (Firebase emulators on the dedicated ports, a clean web
    build, and a background server on the serve-web port).
  - `./foodsavr e2e browser ...` — browser runtime CLI: open/status the app in a
    browser, plus the equivalent Playwright workflow (`playwright`) that can run
    any or all specs under test/e2e/.

Both are non-interactive and return deterministic exit codes: 0 on success,
1 on setup/runtime failure, 2 on usage errors. Background emulators and web
servers started by these commands are torn down again (owned processes only;
already-running services are reused, not killed) unless --no-teardown is given.
"""

from __future__ import annotations

import hashlib
import json
import os
import platform
import shlex
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

from common import capture_cmd, ensure_deps, run_cmd
from emulators import (
    AUTH_PORT,
    FIRESTORE_PORT,
    SERVE_WEB_PORT,
    UI_PORT,
    detect_port_status,
    port_listeners,
    start_emulators,
    stop_emulators,
)

E2E_DIR = "test/e2e"
PLAYWRIGHT_PROJECTS = ("smoke", "chromium", "mobile-chrome")
PROJECT_ID = "demo-project"


def default_base_url(port: int = SERVE_WEB_PORT) -> str:
    return f"http://localhost:{port}"


def _playwright_deps_installed(root: Path) -> bool:
    return (root / E2E_DIR / "node_modules").is_dir()


# ---------------------------------------------------------------------------
# Web server lifecycle (state kept in /tmp, keyed by repo root + port)
# ---------------------------------------------------------------------------


def _state_file(root: Path, port: int) -> Path:
    digest = hashlib.md5(str(root).encode("utf-8")).hexdigest()[:12]
    return Path(tempfile.gettempdir()) / f"foodsavr-e2e-web-{digest}-{port}.json"


def _read_state(root: Path, port: int) -> dict[str, Any]:
    try:
        data = json.loads(_state_file(root, port).read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _write_state(root: Path, pid: int, port: int) -> None:
    _state_file(root, port).write_text(json.dumps({"pid": pid, "port": port}) + "\n", encoding="utf-8")


def _clear_state(root: Path, port: int) -> None:
    _state_file(root, port).unlink(missing_ok=True)


def _pid_is_http_server(pid: int, port: int) -> bool:
    try:
        cmdline = Path(f"/proc/{pid}/cmdline").read_bytes().replace(b"\0", b" ").decode("utf-8", "replace")
    except OSError:
        return False
    return "http.server" in cmdline and str(port) in cmdline


def build_web(root: Path, *, rebuild: bool = False) -> int:
    """Build build/web cleanly (same steps as `./foodsavr run build web`)."""
    if not rebuild and (root / "build/web/index.html").is_file():
        print("Web build present (build/web); skipping build (use --rebuild to force).")
        return 0
    code = ensure_deps(root)
    if code != 0:
        return code
    print("Building web (release)...")
    code = run_cmd(["flutter", "create", ".", "--platforms", "web"], root=root)
    if code != 0:
        return code
    fb_proc = capture_cmd([sys.executable, "scripts/firebase_options.py", "flags"], root=root)
    fb_flags = shlex.split(fb_proc.stdout.strip()) if fb_proc.returncode == 0 and fb_proc.stdout.strip() else []
    code = run_cmd(["flutter", "build", "web", "--release", "--base-href", "/", *fb_flags], root=root)
    if code != 0:
        return code
    code = run_cmd([sys.executable, "scripts/web/deploy_web.py", "stamp"], root=root)
    if code != 0:
        return code
    if (root / "build/web/about").is_dir():
        return run_cmd(
            [sys.executable, "scripts/web/write_landing_config.py", "build/web/about/config.js"],
            root=root,
        )
    return 0


def start_web_server(root: Path, port: int) -> tuple[int, bool]:
    """Serve build/web on port in the background. Returns (exit_code, owned).

    `owned` is True only when this call started the server, so teardown kills
    exactly the processes this CLI started.
    """
    if port_listeners(port):
        print(f"Web server already running on port {port}.")
        return 0, False
    if not (root / "build/web/index.html").is_file():
        print("build/web/index.html is missing; run `./foodsavr e2e app start` (it builds first).", file=sys.stderr)
        return 1, False
    log = Path(tempfile.gettempdir()) / f"foodsavr-e2e-web-{port}.log"
    print(f"Serving build/web at {default_base_url(port)} ...")
    with open(log, "wb") as log_fh:
        proc = subprocess.Popen(
            [sys.executable, "-m", "http.server", str(port), "--bind", "127.0.0.1"],
            cwd=root / "build/web",
            stdout=log_fh,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
    for _ in range(30):
        if port_listeners(port):
            _write_state(root, proc.pid, port)
            return 0, True
        if proc.poll() is not None:
            break
        time.sleep(0.5)
    try:
        proc.terminate()
    except OSError:
        pass
    print(f"Web server did not start on port {port}; see {log}", file=sys.stderr)
    return 1, False


def stop_web_server(root: Path, port: int = SERVE_WEB_PORT) -> bool:
    """Stop the background web server on port (PID file plus any listener)."""
    stopped = False
    state = _read_state(root, port)
    pid = state.get("pid")
    if isinstance(pid, int) and _pid_is_http_server(pid, port):
        try:
            os.kill(pid, signal.SIGKILL)
            stopped = True
        except ProcessLookupError:
            pass
    for listener_pid, _comm in port_listeners(port):
        try:
            os.kill(int(listener_pid), signal.SIGKILL)
            stopped = True
        except (ProcessLookupError, ValueError):
            pass
    _clear_state(root, port)
    return stopped


# ---------------------------------------------------------------------------
# e2e app (plain-syntax app CLI)
# ---------------------------------------------------------------------------


def _emulator_ownership(root: Path) -> tuple[str, bool]:
    """Return (detect_kind, owned) where owned means we must start/stop them."""
    try:
        kind, _lines = detect_port_status()
    except RuntimeError as exc:
        print(str(exc), file=sys.stderr)
        return "unknown", False
    return kind, kind == "free"


def handle_app_start(args: Any, root: Path) -> int:
    port = args.port or SERVE_WEB_PORT
    kind, own_emulators = _emulator_ownership(root)
    if kind == "busy":
        return start_emulators(root)  # prints the busy ports and returns 1
    code = start_emulators(root)
    if code != 0:
        return code
    code = build_web(root, rebuild=args.rebuild)
    if code == 0:
        code, _owned = start_web_server(root, port)
    if code != 0:
        if own_emulators:
            stop_emulators()
        return code
    print(f"FoodSavr E2E app ready: {default_base_url(port)}")
    print(f"  emulators: Firestore {FIRESTORE_PORT}, Auth {AUTH_PORT}, UI {UI_PORT}")
    print("  stop with: ./foodsavr e2e app stop")
    return 0


def handle_app_stop(args: Any, root: Path) -> int:
    port = getattr(args, "port", None) or SERVE_WEB_PORT
    if stop_web_server(root, port):
        print(f"Stopped web server on port {port}.")
    else:
        print(f"No web server running on port {port}.")
    return stop_emulators()


def handle_app_status(args: Any, root: Path) -> int:
    try:
        kind, lines = detect_port_status()
    except RuntimeError as exc:
        kind, lines = "unknown", [str(exc)]
    server_up = bool(port_listeners(SERVE_WEB_PORT))
    payload = {
        "emulators": {
            "state": kind,
            "firestore_port": FIRESTORE_PORT,
            "auth_port": AUTH_PORT,
            "ui_port": UI_PORT,
        },
        "web_server": {"up": server_up, "port": SERVE_WEB_PORT, "url": default_base_url()},
        "playwright_deps_installed": _playwright_deps_installed(root),
    }
    ready = kind == "already" and server_up
    if getattr(args, "json", False):
        print(json.dumps(payload, indent=2, sort_keys=True))
    else:
        print(f"emulators: {kind} (Firestore {FIRESTORE_PORT}, Auth {AUTH_PORT}, UI {UI_PORT})")
        for line in lines:
            print(line)
        print(f"web server: {'up' if server_up else 'down'} ({default_base_url()})")
        print(f"playwright deps: {'installed' if payload['playwright_deps_installed'] else 'missing'} (test/e2e/node_modules)")
        print(f"ready: {'yes' if ready else 'no'}")
    return 0 if ready else 1


def handle_app_seed(args: Any, root: Path) -> int:
    code = start_emulators(root)
    if code != 0:
        return code
    print("Seeding local emulator data using standalone seeder...")
    return run_cmd(["dart", "run", "scripts/seed_database.dart"], root=root)


# ---------------------------------------------------------------------------
# e2e browser (browser runtime CLI: plain syntax + Playwright workflow)
# ---------------------------------------------------------------------------


def _open_url(url: str) -> int:
    print(f"Opening {url} in the default browser...")
    system = platform.system()
    if system == "Darwin":
        cmd = ["open", url]
    elif system == "Linux":
        cmd = ["xdg-open", url]
    else:
        cmd = ["cmd", "/c", "start", url]
    return subprocess.run(cmd, check=False).returncode


def handle_browser_open(args: Any, root: Path) -> int:
    url = args.url or default_base_url()
    if not port_listeners(urlparse(url).port or 80):
        print(f"Nothing is listening at {url}; start it with: ./foodsavr e2e app start", file=sys.stderr)
        return 1
    return _open_url(url)


def handle_browser_status(args: Any, root: Path) -> int:
    base_url = os.environ.get("BASE_URL") or default_base_url()
    try:
        kind, _lines = detect_port_status()
    except RuntimeError as exc:
        kind = f"unknown ({exc})"
    print(f"BASE_URL: {base_url}")
    print(f"FIREBASE_AUTH_EMULATOR_HOST: localhost:{AUTH_PORT}")
    print(f"FIRESTORE_EMULATOR_HOST: localhost:{FIRESTORE_PORT}")
    print(f"emulators: {kind}")
    print(f"playwright deps: {'installed' if _playwright_deps_installed(root) else 'missing'} (test/e2e/node_modules)")
    print("run specs with: ./foodsavr e2e browser playwright [spec ...]")
    return 0


def _normalize_specs(specs: list[str], root: Path) -> list[str] | None:
    """Map user spec arguments to paths relative to test/e2e (tests/<name>)."""
    tests_dir = root / E2E_DIR / "tests"
    available = sorted(p.name for p in tests_dir.glob("*.spec.ts"))
    normalized: list[str] = []
    for spec in specs:
        name = spec.removeprefix("tests/")
        if not name.endswith(".spec.ts"):
            name = f"{name}.spec.ts" if not name.endswith(".ts") else name
        if not (root / E2E_DIR / "tests" / name).is_file():
            print(f"error: spec not found: {spec} (looked for test/e2e/tests/{name})", file=sys.stderr)
            print(f"available specs: {', '.join(available)}", file=sys.stderr)
            return None
        normalized.append(f"tests/{name}")
    return normalized


def handle_browser_playwright(args: Any, root: Path) -> int:
    e2e_dir = root / E2E_DIR
    if not e2e_dir.is_dir():
        print(f"error: {E2E_DIR}/ not found under {root}", file=sys.stderr)
        return 1
    specs = _normalize_specs(list(args.specs or []), root)
    if specs is None:
        return 2

    base_url = args.base_url or os.environ.get("BASE_URL") or default_base_url()
    parsed = urlparse(base_url)
    port = parsed.port or (443 if parsed.scheme == "https" else 80)
    manage_server = parsed.hostname in {"localhost", "127.0.0.1"}

    projects = args.project or list(PLAYWRIGHT_PROJECTS)
    own_emulators = False
    own_server = False
    try:
        kind, own_emulators = _emulator_ownership(root)
        if kind == "busy":
            return start_emulators(root)
        code = start_emulators(root)
        if code != 0:
            return code

        if manage_server:
            if port_listeners(port):
                print(f"Web server already running on port {port}.")
            else:
                code = build_web(root)
                if code != 0:
                    return code
                code, own_server = start_web_server(root, port)
                if code != 0:
                    return code

        if args.install or not _playwright_deps_installed(root):
            print("Installing Playwright dependencies (npm ci)...")
            code = run_cmd(["npm", "ci"], cwd=e2e_dir)
            if code != 0:
                return code
            if args.install:
                print("Installing Playwright chromium browser...")
                code = run_cmd(["npx", "playwright", "install", "chromium"], cwd=e2e_dir)
                if code != 0:
                    return code

        cmd = ["npx", "playwright", "test"]
        for project in projects:
            cmd.append(f"--project={project}")
        cmd.extend(specs)
        env = {
            **os.environ,
            "BASE_URL": base_url,
            "FIREBASE_AUTH_EMULATOR_HOST": f"localhost:{AUTH_PORT}",
            "FIRESTORE_EMULATOR_HOST": f"localhost:{FIRESTORE_PORT}",
            "FIREBASE_PROJECT_ID": os.environ.get("FIREBASE_PROJECT_ID", PROJECT_ID),
        }
        print(f"$ (cd {E2E_DIR} && BASE_URL={base_url} {' '.join(cmd)})")
        return run_cmd(cmd, cwd=e2e_dir, env=env)
    finally:
        if not getattr(args, "no_teardown", False):
            if own_server:
                stop_web_server(root, port)
            if own_emulators:
                stop_emulators()


# ---------------------------------------------------------------------------
# dispatcher
# ---------------------------------------------------------------------------


def handle_e2e(args: Any, root: Path) -> int:
    action = getattr(args, "e2e_action", None)
    if action is None:
        print("Usage: ./foodsavr e2e <app|browser> <command> [options]", file=sys.stderr)
        print("Run `./foodsavr e2e --help` for details.", file=sys.stderr)
        return 2

    if action == "app":
        sub = getattr(args, "app_action", None)
        if sub == "start":
            return handle_app_start(args, root)
        if sub == "stop":
            return handle_app_stop(args, root)
        if sub == "status":
            return handle_app_status(args, root)
        if sub == "seed":
            return handle_app_seed(args, root)
        print("Usage: ./foodsavr e2e app <start|stop|status|seed> [options]", file=sys.stderr)
        return 2

    if action == "browser":
        sub = getattr(args, "browser_action", None)
        if sub == "open":
            return handle_browser_open(args, root)
        if sub == "status":
            return handle_browser_status(args, root)
        if sub == "playwright":
            return handle_browser_playwright(args, root)
        print("Usage: ./foodsavr e2e browser <open|status|playwright> [options]", file=sys.stderr)
        return 2

    print(f"error: unknown e2e action: {action}", file=sys.stderr)
    return 2
