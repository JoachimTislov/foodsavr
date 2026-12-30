"""Shared primitives for the unified FoodSavr CLI."""

from __future__ import annotations

import difflib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Iterable, Mapping

PACKAGE_ROOT = Path(__file__).resolve().parents[2]
DART_WORKFLOW = ".github/workflows/_reusable-dart-checks.yml"

# Canonical list of unattended/agent environment markers (mirrors setupctl.AGENT_ENV_VARS).
AGENT_ENV_VARS = (
    "AGENT_SESSION_ID",
    "CLAUDECODE",
    "CODEX_CI",
    "CODEX_THREAD_ID",
    "CODEX_SANDBOX",
    "AGENT_RUNNER",
    "T3CODE_THREAD_ID",
    "ANTIGRAVITY_CLI",
    "CI",
    "GITHUB_ACTIONS",
)

_PART_GENERATED_RE = re.compile(r"""part\s+['"]([^'"]+\.(?:g|freezed)\.dart)['"]""")


def resolve_root(cwd: Path | None = None) -> Path:
    """Resolve the active FoodSavr repository/worktree root.

    Precedence:
      1. FOODSAVR_ROOT environment variable
      2. Current git worktree toplevel if it contains pubspec.yaml + scripts/cli
      3. Repository root containing this CLI package
    """
    override = os.environ.get("FOODSAVR_ROOT")
    if override:
        return Path(override).resolve()
    start = cwd or Path.cwd()
    try:
        proc = subprocess.run(
            ["git", "rev-parse", "--show-toplevel"],
            cwd=start,
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        if proc.returncode == 0 and proc.stdout.strip():
            candidate = Path(proc.stdout.strip()).resolve()
            if (candidate / "pubspec.yaml").is_file() and (candidate / "scripts/cli").is_dir():
                return candidate
    except (OSError, subprocess.TimeoutExpired):
        pass
    return PACKAGE_ROOT


def is_unattended_env(env: Mapping[str, str] | None = None) -> bool:
    source = os.environ if env is None else env
    return any(bool(source.get(key)) for key in AGENT_ENV_VARS)


def is_interactive_tty(env: Mapping[str, str] | None = None) -> bool:
    """True only when attached to an interactive human terminal (not CI/agent)."""
    if is_unattended_env(env):
        return False
    return bool(sys.stdin.isatty() and sys.stdout.isatty())


def suggest_close(token: str, candidates: Iterable[str], *, limit: int = 3) -> list[str]:
    return difflib.get_close_matches(token, list(candidates), n=limit, cutoff=0.45)


def run_cmd(
    argv: list[str],
    *,
    root: Path | None = None,
    cwd: Path | None = None,
    env: Mapping[str, str] | None = None,
    dry_run: bool = False,
) -> int:
    """Run a command synchronously and return its exit code."""
    workdir = cwd or root or resolve_root()
    if dry_run:
        print(f"[dry-run] $ {shlex.join(argv)}")
        return 0
    try:
        proc = subprocess.run(argv, cwd=workdir, env=None if env is None else dict(env), check=False)
        return proc.returncode
    except FileNotFoundError:
        print(f"error: executable not found: {argv[0]}", file=sys.stderr)
        return 127


def capture_cmd(
    argv: list[str],
    *,
    root: Path | None = None,
    cwd: Path | None = None,
    timeout: int = 30,
) -> subprocess.CompletedProcess[str]:
    workdir = cwd or root or resolve_root()
    try:
        return subprocess.run(
            argv,
            cwd=workdir,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (FileNotFoundError, subprocess.TimeoutExpired) as exc:
        return subprocess.CompletedProcess(argv, 127, "", str(exc))


def current_branch(root: Path) -> str:
    proc = capture_cmd(["git", "rev-parse", "--abbrev-ref", "HEAD"], root=root)
    return proc.stdout.strip() if proc.returncode == 0 and proc.stdout.strip() else "HEAD"


def resolve_github_repo(root: Path, explicit: str | None = None) -> str:
    if explicit:
        return explicit
    proc = capture_cmd(["gh", "repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner"], root=root)
    if proc.returncode == 0 and proc.stdout.strip():
        return proc.stdout.strip()
    raise RuntimeError("Could not determine GitHub repository; pass --repo OWNER/NAME or authenticate with `gh`.")


def firebase_define_flags(root: Path) -> list[str]:
    """Lazily resolve dotenv + Firebase dart-define flags (only when running/building Flutter)."""
    flags: list[str] = []
    if (root / ".env").is_file():
        flags.append("--dart-define-from-file=.env")
    proc = capture_cmd([sys.executable, "scripts/firebase_options.py", "flags"], root=root, timeout=30)
    if proc.returncode == 0 and proc.stdout.strip():
        flags.extend(shlex.split(proc.stdout.strip()))
    return flags


def read_ci_flutter_pin(root: Path) -> str:
    pin_file = root / DART_WORKFLOW
    if not pin_file.is_file():
        raise RuntimeError(f"Could not find {DART_WORKFLOW} to read the CI Flutter pin.")
    match = re.search(r"flutter-version:\s*([\d.]+)", pin_file.read_text(encoding="utf-8"))
    if not match:
        raise RuntimeError(f"Could not read the CI Flutter pin from {DART_WORKFLOW}.")
    return match.group(1)


def check_flutter_pin(root: Path) -> str:
    """Verify the `flutter` executable on PATH matches CI's pinned version; return its path."""
    pinned = read_ci_flutter_pin(root)
    flutter = shutil.which("flutter")
    if not flutter:
        raise RuntimeError(
            f"flutter is not on PATH. CI pins Flutter {pinned} ({DART_WORKFLOW}). "
            "Install that SDK and put its bin directory first on PATH."
        )
    actual = ""
    try:
        proc = subprocess.run([flutter, "--version", "--machine"], capture_output=True, text=True, timeout=180)
        raw = proc.stdout or ""
        start = raw.find("{")
        if start >= 0:
            actual = json.loads(raw[start:]).get("frameworkVersion", "")
    except (OSError, json.JSONDecodeError, subprocess.TimeoutExpired):
        actual = ""
    if actual != pinned:
        raise RuntimeError(
            f"Flutter {actual or 'unknown'} ({flutter}) does not match the CI pin {pinned} ({DART_WORKFLOW}).\n"
            "Install that SDK and put it first on PATH. "
            "`python3 scripts/ci/local_ci.py --flutter-bin` prints a matching binary when one is installed."
        )
    return flutter


def find_missing_generated_files(root: Path) -> list[str]:
    missing: list[str] = []
    for base in (root / "lib", root / "packages"):
        if not base.is_dir():
            continue
        for path in base.rglob("*.dart"):
            if ".dart_tool" in path.parts or path.name.endswith((".g.dart", ".freezed.dart")):
                continue
            text = path.read_text(encoding="utf-8", errors="replace")
            for name in _PART_GENERATED_RE.findall(text):
                target = path.parent / name
                if not target.exists():
                    missing.append(target.relative_to(root).as_posix())
    return sorted(missing)


def ensure_deps(root: Path, *, check_pin: bool = True) -> int:
    """Check CI Flutter pin, run `flutter pub get` when pubspec changed, and generate missing code."""
    flutter = "flutter"
    if check_pin:
        try:
            flutter = check_flutter_pin(root)
        except RuntimeError as exc:
            print(f"error: {exc}", file=sys.stderr)
            return 1

    stamp = root / ".deps-stamp"
    inputs = [root / "pubspec.yaml", root / "pubspec.lock"]
    needs_pub_get = not stamp.exists() or any(
        p.exists() and p.stat().st_mtime > stamp.stat().st_mtime for p in inputs
    )
    if needs_pub_get:
        print("Getting dependencies...")
        proc = subprocess.run([flutter, "pub", "get"], cwd=root, stdout=subprocess.DEVNULL, check=False)
        if proc.returncode != 0:
            return proc.returncode
        stamp.touch()

    missing = find_missing_generated_files(root)
    if missing:
        print("Generated files are missing; running build_runner...")
        for item in missing:
            print(f"  {item}")
        dart_bin = str(Path(flutter).parent / "dart") if Path(flutter).is_file() else "dart"
        code = run_cmd([dart_bin, "run", "build_runner", "build", "--delete-conflicting-outputs"], root=root)
        if code != 0:
            return code
    return 0
