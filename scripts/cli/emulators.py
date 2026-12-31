"""Firebase emulator lifecycle management (single source of truth for local ports)."""

from __future__ import annotations

import os
import platform
import re
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

# Same emulator ports as .github/actions/start-firebase-emulators/action.yml and
# lib/utils/config.dart. Ports stay off Firebase defaults (Auth 9099, Firestore 8080,
# UI 4000) so an unrelated server on 8080 does not block the emulators.
AUTH_PORT = 4337
FIRESTORE_PORT = 8737
UI_PORT = 4077
HUB_PORT = 9177
# Local web server port for serving build/web during E2E runs. Off the emulator
# ports and off 8080, so it never competes with the Firestore emulator or a
# stray server. Same default as `./foodsavr run build web --serve --port`.
SERVE_WEB_PORT = 8738

FIREBASE_JSON_TEMPLATE = """{
  "firestore": {
    "rules": "firestore.rules"
  },
  "emulators": {
    "auth": { "port": 4337 },
    "firestore": { "port": 8737 },
    "ui": { "enabled": true, "port": 4077 }
  }
}
"""

EMULATOR_PROCS = {"java", "node", "firebase"}
EMULATOR_LOG = Path("/tmp/firebase-emulators.log")


def ensure_firebase_json(root: Path) -> None:
    """Ensure firebase.json exists and is not a broken symlink."""
    target = root / "firebase.json"
    if target.is_symlink() and not target.exists():
        raise RuntimeError(
            f"firebase.json is a broken symlink ({os.readlink(target)}).\n"
            "Restore the target or remove the link, then retry."
        )
    if not target.exists():
        link_script = root / "scripts/link_local_files.sh"
        if link_script.is_file():
            subprocess.run(["bash", str(link_script), "--quiet", str(root), str(root)], cwd=root, check=False)
    if target.is_symlink() and not target.exists():
        raise RuntimeError(
            f"firebase.json is a broken symlink ({os.readlink(target)}).\n"
            "Restore the target or remove the link, then retry."
        )
    if not target.exists():
        target.write_text(FIREBASE_JSON_TEMPLATE, encoding="utf-8")
        print(f"Wrote firebase.json emulator config (Auth {AUTH_PORT}, Firestore {FIRESTORE_PORT}, UI {UI_PORT}).")


def port_listeners(port: int) -> list[tuple[str, str]]:
    """Return [(pid, comm)] listening on TCP port using lsof."""
    proc = subprocess.run(
        ["lsof", "-nP", "-t", f"-iTCP:{port}", "-sTCP:LISTEN"],
        capture_output=True,
        text=True,
        check=False,
    )
    rows: list[tuple[str, str]] = []
    seen: set[str] = set()
    for token in proc.stdout.split():
        if not token.isdigit() or token in seen:
            continue
        seen.add(token)
        ps = subprocess.run(["ps", "-p", token, "-o", "comm="], capture_output=True, text=True, check=False)
        comm = (ps.stdout or "").strip() or "unknown"
        rows.append((token, comm.rsplit("/", 1)[-1]))
    return rows


def hidden_listen_ports() -> set[int]:
    """Read /proc/net/tcp{,6} so listeners owned by other users/namespaces stay visible."""
    found: set[int] = set()
    for proc_path in ("/proc/net/tcp", "/proc/net/tcp6"):
        try:
            with open(proc_path, encoding="utf-8") as fh:
                next(fh, None)
                for line in fh:
                    parts = line.split()
                    if len(parts) < 4 or parts[3] != "0A":
                        continue
                    found.add(int(parts[1].split(":")[1], 16))
        except OSError:
            continue
    return found


def detect_port_status() -> tuple[str, list[str]]:
    """Return ('already'|'busy'|'free', detail_lines)."""
    if shutil.which("lsof") is None:
        raise RuntimeError("lsof is required to see which emulator port is in use.")
    ports = [(FIRESTORE_PORT, "Firestore"), (AUTH_PORT, "Auth"), (UI_PORT, "emulator UI")]
    found = {port: port_listeners(port) for port, _role in ports}
    hidden = hidden_listen_ports()
    app_listeners = found[FIRESTORE_PORT] + found[AUTH_PORT]
    foreign = [name for _pid, name in app_listeners if name not in EMULATOR_PROCS]
    if found[FIRESTORE_PORT] and found[AUTH_PORT] and not foreign:
        return "already", []
    lines: list[str] = []
    for port, role in ports:
        rows = found[port]
        if rows:
            for pid, name in rows:
                lines.append(f"  {role} port {port}: {name} (pid {pid})")
        elif port in hidden:
            lines.append(f"  {role} port {port}: in use, process not visible to this user")
    if lines:
        return "busy", lines
    return "free", []


def start_emulators(root: Path, *, timeout_seconds: int = 120) -> int:
    try:
        ensure_firebase_json(root)
        kind, lines = detect_port_status()
    except RuntimeError as exc:
        print(str(exc), file=sys.stderr)
        return 1

    if kind == "already":
        print("Firebase Emulators already running")
        return 0
    if kind == "busy":
        print("Cannot start Firebase emulators. A required port is already in use:", file=sys.stderr)
        for line in lines:
            print(line, file=sys.stderr)
        print(
            f"The app connects to Firestore on {FIRESTORE_PORT} and Auth on {AUTH_PORT} (lib/utils/config.dart). "
            "`foodsavr run chrome` does not choose another port.",
            file=sys.stderr,
        )
        print("Free the port, or stop a previous suite with: ./foodsavr run emulators stop", file=sys.stderr)
        return 1
    if shutil.which("firebase") is None:
        print("firebase CLI is not on PATH. Install the Firebase CLI (CI uses firebase-tools@15) and retry.", file=sys.stderr)
        return 1

    print("Starting Firebase Emulators...")
    env = dict(os.environ)
    env.pop("LD_LIBRARY_PATH", None)
    with open(EMULATOR_LOG, "wb") as log_fh:
        proc = subprocess.Popen(
            ["firebase", "emulators:start", "--project", "demo-project"],
            cwd=root,
            env=env,
            stdout=log_fh,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )

    for _ in range(timeout_seconds):
        if port_listeners(FIRESTORE_PORT) and port_listeners(AUTH_PORT):
            return 0
        if proc.poll() is not None:
            print("Firebase emulator process exited during startup.", file=sys.stderr)
            tail = _tail_log(EMULATOR_LOG, 20)
            if re.search(r"port.*taken|already in use|EADDRINUSE", tail, re.IGNORECASE):
                print(
                    f"A port was taken while the emulators were starting "
                    f"(Firestore {FIRESTORE_PORT}, Auth {AUTH_PORT}, UI {UI_PORT}).",
                    file=sys.stderr,
                )
            if tail:
                print(tail, file=sys.stderr)
            return 1
        time.sleep(1)

    print(f"Firebase emulators did not become ready within {timeout_seconds}s.", file=sys.stderr)
    tail = _tail_log(EMULATOR_LOG, 20)
    if tail:
        print(tail, file=sys.stderr)
    try:
        proc.terminate()
    except OSError:
        pass
    return 1


def stop_emulators() -> int:
    """Stop any processes listening on the Firebase emulator ports."""
    proc = subprocess.run(
        [
            "lsof", "-nP", "-t",
            f"-i:{FIRESTORE_PORT}", f"-i:{HUB_PORT}", f"-i:{AUTH_PORT}", f"-i:{UI_PORT}",
            "-sTCP:LISTEN",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    pids = sorted({tok for tok in proc.stdout.split() if tok.isdigit()})
    if not pids:
        print("No Firebase Emulators running")
        return 0
    print("Killing Firebase Emulators...")
    for pid in pids:
        try:
            os.kill(int(pid), signal.SIGKILL)
        except ProcessLookupError:
            pass
    return 0


def open_emulator_ui() -> int:
    url = f"http://localhost:{UI_PORT}"
    print(f"Opening Firebase Emulator UI in browser ({url})...")
    system = platform.system()
    if system == "Darwin":
        cmd = ["open", url]
    elif system == "Linux":
        cmd = ["xdg-open", url]
    else:
        cmd = ["cmd", "/c", "start", url]
    return subprocess.run(cmd, check=False).returncode


def _tail_log(path: Path, lines: int) -> str:
    try:
        content = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return ""
    return "\n".join(content[-lines:])
