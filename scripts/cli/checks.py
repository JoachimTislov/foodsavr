"""Local code quality, Dart check pipeline, caching, and test selection."""

from __future__ import annotations

import hashlib
import os
import re
import subprocess
import sys
import time
from pathlib import Path

from common import capture_cmd, ensure_deps, run_cmd

# Every input the CI dart group selects on (GROUPS["dart"].paths in scripts/ci/local_ci.py):
# all Dart files plus assets, manifests, locks and the gate workflows, so a
# lock-only or asset-only change cannot stay cached green.
CHECK_HASH_ROOTS = (
    "lib",
    "test",
    "packages",
    "assets",
    "web",
    "integration_test",
    "test_driver",
    "deploy/remote-config",
    "specs/registries",
    "scripts/ci",
    "design/WIDGETS.md",
    "pubspec.yaml",
    "pubspec.lock",
    "analysis_options.yaml",
    ".github/workflows/pull-request.yml",
    ".github/workflows/_reusable-dart-checks.yml",
)

EXCLUDED_DIRS = {".git", ".dart_tool", "node_modules", "build"}

# Ordered pipeline: rewrites (fix, fmt) run before every verifying step so the
# hash stored after the run covers the exact tree that was analyzed and tested.
CHECK_PIPELINE_STEPS: tuple[tuple[str, list[str]], ...] = (
    ("pub-get", ["flutter", "pub", "get"]),
    ("build", ["dart", "run", "build_runner", "build", "--delete-conflicting-outputs"]),
    ("fix", ["dart", "fix", "--apply"]),
    ("fmt", ["dart", "format", "."]),
    ("analyze", ["flutter", "analyze", "--fatal-infos", "--fatal-warnings", "--no-pub"]),
    ("test", ["__selected_tests__"]),
    ("locale-check", ["dart", "run", "scripts/locale/check_localizations.dart"]),
    ("shape-sync", ["dart", "run", "scripts/ci/check_shape_sync.dart"]),
    ("di-roots", ["dart", "run", "scripts/ci/check_di_roots.dart"]),
    ("domain-imports", ["dart", "run", "scripts/ci/check_domain_imports.dart"]),
    ("web-js", ["python3", "scripts/ci/check_web_js.py"]),
)


def _load_local_ci(root: Path):
    ci_dir = str(root / "scripts/ci")
    if ci_dir not in sys.path:
        sys.path.insert(0, ci_dir)
    import local_ci  # type: ignore

    return local_ci


def _collect_hash_files(root: Path) -> list[Path]:
    found: set[Path] = set()

    def walk(path: Path) -> None:
        if path.is_file():
            found.add(path)
            return
        if not path.is_dir():
            return
        for dirpath, dirnames, filenames in os.walk(path):
            dirnames[:] = [d for d in dirnames if d not in EXCLUDED_DIRS]
            base = Path(dirpath)
            for name in filenames:
                found.add(base / name)

    for rel in CHECK_HASH_ROOTS:
        candidate = root / rel
        if candidate.exists():
            walk(candidate)

    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in EXCLUDED_DIRS]
        base = Path(dirpath)
        for name in filenames:
            if name.endswith(".dart"):
                found.add(base / name)

    return sorted(found, key=lambda p: p.relative_to(root).as_posix())


def compute_check_hash(root: Path) -> str:
    """Compute a deterministic SHA-256 digest across all Dart check inputs."""
    outer = hashlib.sha256()
    for path in _collect_hash_files(root):
        rel = path.relative_to(root).as_posix()
        file_hash = hashlib.sha256(path.read_bytes()).hexdigest()
        outer.update(f"{file_hash}  {rel}\n".encode("utf-8"))
    return outer.hexdigest()


def _changed_files_for_tests(root: Path) -> tuple[list[str], bool]:
    """Return (all_changed_files, has_uncommitted_changes)."""
    upstream = capture_cmd(["git", "--no-pager", "diff", "--name-only", "@{upstream}..HEAD"], root=root)
    staged = capture_cmd(["git", "--no-pager", "diff", "--name-only", "--cached"], root=root)
    unstaged = capture_cmd(["git", "--no-pager", "diff", "--name-only"], root=root)
    untracked = capture_cmd(["git", "--no-pager", "ls-files", "--others", "--exclude-standard"], root=root)

    committed_files = upstream.stdout.splitlines() if upstream.returncode == 0 else []
    dirty_files = [
        *staged.stdout.splitlines(),
        *unstaged.stdout.splitlines(),
        *untracked.stdout.splitlines(),
    ]
    all_files = sorted({f.strip() for f in [*committed_files, *dirty_files] if f.strip()})
    has_dirty = any(f.strip() for f in dirty_files)
    return all_files, has_dirty


def run_selected_tests(
    root: Path,
    *,
    env: dict[str, str] | None = None,
    force_all: bool = False,
    relevant: bool = False,
    skip_deps: bool = False,
) -> int:
    """Run CI-filter-selected Dart tests (or full / relevant tests)."""
    if relevant:
        return run_cmd([sys.executable, "scripts/ci/relevant_tests.py", "--run"], root=root, env=env)
    if not skip_deps:
        code = ensure_deps(root)
        if code != 0:
            return code

    run_env = dict(os.environ if env is None else env)
    if force_all:
        run_env["FORCE_ALL"] = "true"
        run_env["SELECTED_FILES"] = "ALL"
        return run_cmd(["dart", "run", "scripts/ci/run_tests.dart"], root=root, env=run_env)

    print("Checking for test-relevant changes in local commits or staged changes...")
    local_ci = _load_local_ci(root)
    files, has_dirty = _changed_files_for_tests(root)
    if not local_ci.ci_filters(files)["dart"]:
        print("No test-relevant changes detected in local commits or staged changes. Skipping tests.")
        return 0

    if has_dirty:
        print("Uncommitted changes present; running the full suite.")
        run_env["FORCE_ALL"] = "true"
        run_env["SELECTED_FILES"] = "ALL"
        return run_cmd(["dart", "run", "scripts/ci/run_tests.dart"], root=root, env=run_env)

    proc = subprocess.run(
        ["dart", "run", "scripts/ci/select_tests.dart"],
        cwd=root,
        env=run_env,
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        if proc.stdout:
            print(proc.stdout, end="")
        if proc.stderr:
            print(proc.stderr, end="", file=sys.stderr)
        return proc.returncode
    match = re.search(r"^files=(.*)$", proc.stdout or "", re.MULTILINE)
    selected = match.group(1).strip() if match else ""
    if not selected:
        print("foodsavr check test: the test selection is empty; failing instead of reporting green.", file=sys.stderr)
        return 1
    print("Running the selected tests...")
    run_env["SELECTED_FILES"] = selected
    return run_cmd(["dart", "run", "scripts/ci/run_tests.dart"], root=root, env=run_env)


def run_check_pipeline(root: Path, *, no_cache: bool = False) -> int:
    """Run the full local Dart + repo quality check pipeline without shelling into Make."""
    cache_file = root / ".check.sha256"
    if not no_cache and cache_file.is_file():
        current_hash = compute_check_hash(root)
        if cache_file.read_text(encoding="utf-8").strip() == current_hash:
            print("Code matches cached check. Skipping duplicate checks...")
            return 0

    local_ci = _load_local_ci(root)
    reason = local_ci.precheck("dart")
    if reason:
        print(f"foodsavr check: {reason}", file=sys.stderr)
        return 1

    env = dict(os.environ)
    try:
        local_ci.dart_environment(env)
        with local_ci.dart_workspace() as snapshot:
            for step_name, cmd in CHECK_PIPELINE_STEPS:
                if step_name == "test":
                    code = run_selected_tests(root, env=env, skip_deps=True)
                    if code != 0:
                        print(f"foodsavr check: {step_name} failed (exit {code})", file=sys.stderr)
                        return code
                    continue
                result = local_ci.run_commands([cmd], env, True, time.monotonic(), step_name, snapshot)
                if result.status == "FAIL":
                    print(f"foodsavr check: {result.detail}", file=sys.stderr)
                    return 1
    except (OSError, RuntimeError, subprocess.CalledProcessError) as exc:
        print(f"foodsavr check: {exc}", file=sys.stderr)
        return 1

    print("All checks passed! Caching result...")
    cache_file.write_text(compute_check_hash(root) + "\n", encoding="utf-8")
    return 0


def run_clean(root: Path) -> int:
    print("Cleaning build artifacts...")
    code = run_cmd(["flutter", "clean"], root=root)
    for name in (".deps-stamp", ".check.sha256"):
        (root / name).unlink(missing_ok=True)
    return code
