#!/usr/bin/env python3
"""Run the CI checks for the areas a branch changes, locally.

Groups mirror the suites of pull-request.yml (ADR 0006). `agents` and `docs` are
the exact commands their jobs run; `dart` is kept equal to `Check & Test`
(_reusable-dart-checks.yml) by test_local_ci.py. A passing group is cached per clean
tree.

`--pre-push` runs only fast, change-scoped static checks (`pre_push_commands`).
build_runner, full analysis, the docs build and the test suites are left to PR CI;
scripts/ci/relevant_tests.py runs the affected tests on demand.

The workflow decides which suites run with `--ci-filters`, from the same group paths
(`paths`, not `local_paths`) and the CI-only filters below, so CI and this mirror
cannot select different suites for one change.
"""

from __future__ import annotations

import argparse
import fcntl
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager, redirect_stdout
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
STATE = ROOT / ".agents/state/local-ci"
CI_ONLY = "Web smoke, E2E, Firestore rules, dependency review (Android checks: manual dispatch and PRs)"
DART_WORKFLOW = ".github/workflows/_reusable-dart-checks.yml"
WEB_WORKFLOW = ".github/workflows/_reusable-web-playwright.yml"

AGENT_JSON = [
    ".agents/policies/default.json", ".agents/github/labels.json", ".agents/policies/schema.json",
    ".agents/runners/providers.json", ".agents/runners/providers.schema.json",
    ".agents/runners/router.json", ".agents/runners/router.schema.json",
    ".agents/workflows/schema.json", ".agents/workflows/result.schema.json",
    ".agents/policies/agent-implement.json",
    ".agents/system.json", ".agents/system.schema.json",
    ".agents/telemetry/record.schema.json", ".agents/telemetry/storage.schema.json",
    ".agents/telemetry/storage.json",
]


@dataclass
class Group:
    paths: list[str]
    commands: list[list[str]]
    env: dict[str, str] = field(default_factory=dict)
    local_paths: tuple[str, ...] = ()


# Python tests are discovered per directory (`test_*.py`) so new test files run without a list edit.
PYTHON_TEST_DIRS = ("agents", "cli", "docs", "github", "secrets", "setup", "monitoring", "ci", "web", "human")

GROUPS: dict[str, Group] = {
    "agents": Group(
        # Workflow parity is checked for paths; local_paths extend local coverage.
        local_paths=("scripts/git_bisect.py", "scripts/link_local_files.sh", "scripts/create_worktree.sh"),
        paths=[
            ".agents/**", "AGENTS.md", "CLAUDE.md", "GEMINI.md", "scripts/agents/**", "scripts/github/**",
            "scripts/secrets/**", "scripts/monitoring/**", "scripts/ci/*.py", "web/**", ".githooks/**", ".agents/github/**",
            ".github/workflows/ops-maintenance.yml", ".github/workflows/merge-gate.yml",
            ".github/workflows/release.yml", "foodsavr", "scripts/cli/**", "scripts/web/**",
            "specs/**", "docs/**", "doc/**",
            ".github/workflows/pull-request.yml", ".claude/**", ".gemini/**", ".github/agents/**",
            ".github/instructions/**", ".github/copilot-instructions.md", ".github/workflows/agent-ops.yml",
            DART_WORKFLOW, WEB_WORKFLOW,
            "scripts/human/**", "scripts/setup/agent_router.sh",
            "scripts/setup/setupctl.py", "scripts/setup/test_*.py",
            "scripts/seed_global_catalog.py", "scripts/test_*.py",
            "lib/mock_data/global_products.dart", "lib/constants/product_categories.dart",
            "log/**", "logs/**", "**/*.jsonl", "**/*.log", "!.agents/events/**",
        ],
        commands=[
            ["python3", "-m", "py_compile", "foodsavr", "scripts/cli/foodsavr.py", "scripts/cli/common.py",
             "scripts/cli/checks.py", "scripts/cli/emulators.py", "scripts/cli/e2e.py", "scripts/cli/handlers.py",
             "scripts/cli/interactive.py", "scripts/cli/todo.py",
             "scripts/agents/agentctl.py", "scripts/agents/agent_skills.py",
             "scripts/agents/traceability.py", "scripts/agents/trace_facts.py", "scripts/agents/redaction.py",
             "scripts/agents/check_logs.py", "scripts/agents/system_status.py",
             "scripts/agents/harness_usage.py", "scripts/agents/usage_overview.py", "scripts/setup/setupctl.py",
             "scripts/seed_global_catalog.py", "scripts/monitoring/fault_schema.py", "scripts/monitoring/fault_intake.py",
             "scripts/monitoring/verify_and_close.py", "scripts/monitoring/check_healing_patch.py",
             "scripts/monitoring/poll_firebase_telemetry.py", "scripts/monitoring/feedback_schema.py",
             "scripts/monitoring/poll_feedback.py", "scripts/monitoring/feedback_intake.py",
             "scripts/github/merge_gate.py", "scripts/github/pr_review.py"],
            ["python3", "scripts/agents/check_logs.py"],
            ["python3", "scripts/ci/check_web_js.py"],
            ["python3", "-m", "unittest", "discover", "-b", "-s", "scripts", "-p", "test_*.py"],
            *[["python3", "-m", "unittest", "discover", "-b", "-s", f"scripts/{d}", "-p", "test_*.py"]
              for d in PYTHON_TEST_DIRS],
            ["scripts/agents/agentctl", "skills", "check"],
            ["scripts/agents/agentctl", "heal"],
            ["scripts/agents/agentctl", "workflow", "validate", ".agents/workflows/repository-health.json"],
            ["scripts/agents/agentctl", "router", "plan", ".agents/workflows/repository-health.json"],
            ["scripts/agents/agentctl", "workflow", "validate", ".agents/workflows/implement-issue.json"],
            ["env", "AGENT_POLICY_FILE=.agents/policies/agent-implement.json",
             "scripts/agents/agentctl", "router", "plan", ".agents/workflows/implement-issue.json"],
            ["scripts/agents/agentctl", "workflow", "validate", ".agents/workflows/integrate-pr.json"],
            ["scripts/agents/agentctl", "router", "plan", ".agents/workflows/integrate-pr.json"],
            ["scripts/agents/agentctl", "doctor"],
            ["scripts/agents/agentctl", "status", "--offline", "-o", "json"],
            *[["scripts/agents/agentctl", "policy", "compile", "--provider", p]
              for p in ("antigravity", "codex", "claude", "opencode", "gemini", "vibe", "copilot")],
            *[["python3", "-m", "json.tool", f] for f in AGENT_JSON],
        ],
    ),
    "docs": Group(
        paths=["doc/**", "specs/**", "assets/logos/**", "*.md", "mkdocs.yml", "scripts/docs/**",
               "scripts/ci/local_ci.py", ".github/workflows/pull-request.yml", ".github/workflows/release.yml"],
        commands=[
            ["{python}", "scripts/docs/integration_index.py", "--check"],
            ["{python}", "scripts/docs/prepare.py"],
            ["{python}", "-m", "mkdocs", "build", "--strict"],
            ["{python}", "scripts/docs/check_site.py", "build/docs-site"],
        ],
    ),
    "dart": Group(
        paths=["**.dart", "lib/**", "packages/**", "test/**", "assets/**", "!assets/changelog/**",
               "design/WIDGETS.md",
               "specs/registries/feature-modules.yaml",
               "deploy/remote-config/**",
               "scripts/ci/*.dart", "scripts/infra/*.dart", "scripts/ci/di_roots_baseline.txt",
               "scripts/ci/domain_imports_baseline.txt", "pubspec.yaml", "pubspec.lock",
               "analysis_options.yaml", "integration_test/**", "test_driver/**", DART_WORKFLOW],
        commands=[
            ["flutter", "pub", "get"],
            ["dart", "format", "--output=none", "--set-exit-if-changed", "."],
            ["dart", "run", "build_runner", "build", "--delete-conflicting-outputs"],
            ["flutter", "analyze", "--fatal-infos", "--fatal-warnings", "--no-pub"],
            ["dart", "run", "scripts/locale/check_localizations.dart"],
            ["dart", "run", "scripts/ci/check_shape_sync.dart"],
            ["dart", "run", "scripts/ci/check_di_roots.dart"],
            ["dart", "run", "scripts/ci/check_domain_imports.dart"],
            ["dart", "run", "scripts/ci/select_tests.dart"],
            ["dart", "run", "scripts/ci/run_tests.dart"],
        ],
    ),
    "release": Group(
        paths=["scripts/release/**", ".github/workflows/release.yml", ".github/workflows/manual-tools.yml"],
        commands=[
            ["node", "--test", "scripts/release/release_gate.test.cjs"],
            ["python3", "-m", "unittest", "discover", "-b", "-s", "scripts/release", "-p", "*_test.py"],
        ],
    ),
    "infra": Group(
        # The `Validate manifests and test levels CLI` job runs for `paths`.
        paths=["deploy/**", "packages/foodsavr_deploy/**", "scripts/infra/**", "infra/terraform/**",
               ".github/workflows/release.yml", ".github/workflows/pull-request.yml",
               ".github/workflows/ops-maintenance.yml"],
        # test_bootstrap.py runs these scripts from a copied fixture tree.
        local_paths=("scripts/setup/setupctl.py", "scripts/github/promote_release.py",
                     "scripts/github/release_topology.py", "scripts/github/checks.py"),
        commands=[
            ["python3", "-m", "unittest", "discover", "-b", "-s", "scripts/infra", "-p", "test_*.py"],
        ],
    ),
    "workflows": Group(paths=[".github/workflows/**", ".github/actions/**"], commands=[["actionlint"]]),
}


# Path filters of pull-request.yml that have no local group: the CI-only suites
# (CI_ONLY), Go BFF, and dependency review. Validation targets (`web`, `rules`,
# `android`) mirror the `--target` scopes that already_tested.sh reuses in the
# `Detect changed areas` job.
CI_FILTERS: dict[str, list[str]] = {
    "web": [
        "lib/**", "packages/**", "!packages/foodsavr_deploy/**", "!packages/foodsavr_cli/**",
        "web/**", "assets/**", "!assets/changelog/**", "pubspec.yaml", "pubspec.lock", "test/e2e/**",
        WEB_WORKFLOW,
    ],
    "rules": ["firestore-rules/**", "firestore.rules", WEB_WORKFLOW],
    "android": [
        "lib/**", "packages/**", "!packages/foodsavr_deploy/**", "!packages/foodsavr_cli/**",
        "android/**", "assets/**", "!assets/changelog/**", "pubspec.yaml", "pubspec.lock",
        "integration_test/**", "test_driver/**",
        "scripts/ci/android_smoke.sh", "scripts/ci/run_integration_selection.sh",
        ".github/workflows/pull-request.yml",
        ".github/actions/setup-flutter-app/**", ".github/actions/setup-gradle/**",
        ".github/actions/start-firebase-emulators/**",
    ],
    "bff": ["services/integration-bff/**", ".github/workflows/pull-request.yml"],
    "deps": ["pubspec.yaml", "pubspec.lock", "packages/*/pubspec.yaml", "**/package.json", "**/package-lock.json",
             "scripts/docs/requirements.txt", "android/**/build.gradle*", "android/gradle/**",
             ".github/workflows/pull-request.yml"],
}
# Push path filters of release.yml (hosting: develop and channels; web: channels; docs:
# develop). Its `on.push.paths` is their union, so pushes that touch none boot nothing.
RELEASE_FILTERS: dict[str, list[str]] = {
    "hosting": ["lib/**", "web/**", "assets/**", "pubspec.yaml", "pubspec.lock", "packages/**",
                ".github/workflows/release.yml", "scripts/web/**", "deploy/instance.yaml",
                "design/**", "tool/widgetbook/**"],
    "web": ["lib/**", "packages/**", "web/**", "assets/**", "pubspec.yaml", "pubspec.lock",
            ".github/workflows/release.yml", ".github/actions/setup-flutter-app/**"],
    # Published Pages sources only (ADR 0016): prepare.py stages just these `doc/` pages,
    # so historical/research docs under `doc/` stay in the `docs` CI group (whose paths
    # still cover all of `doc/**` for the integration index check) without publishing.
    "docs": ["doc/pages-home.md", "doc/humans.md", "doc/local-web.md", "doc/local-e2e.md", "doc/test-strategy.md",
             "specs/**", "assets/logos/**", "*.md", "mkdocs.yml", "scripts/docs/**",
             "scripts/ci/local_ci.py", ".github/workflows/pull-request.yml", ".github/workflows/release.yml"],
}
# Groups whose suites pull-request.yml runs; `workflows` (actionlint) is local only.
CI_GROUPS = ("agents", "docs", "dart", "release", "infra")


def release_filters(files: list[str]) -> dict[str, bool]:
    """Push path decisions of release.yml for changed files."""
    return {name: any(path_matches(patterns, f) for f in files) for name, patterns in RELEASE_FILTERS.items()}


def ci_filters(files: list[str]) -> dict[str, bool]:
    """Suite decisions of pull-request.yml for changed files (workflow `paths` only)."""
    decisions = {name: any(path_matches(GROUPS[name].paths, f) for f in files) for name in CI_GROUPS}
    decisions.update({name: any(path_matches(patterns, f) for f in files) for name, patterns in CI_FILTERS.items()})
    return decisions


def glob_re(pattern: str) -> re.Pattern[str]:
    """GitHub Actions path-filter semantics: `**` crosses `/`, `*` does not."""
    out = ""
    i = 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out += "(?:.*/)?"
            i += 3
        elif pattern.startswith("**", i):
            out += ".*"
            i += 2
        elif pattern[i] == "*":
            out += "[^/]*"
            i += 1
        else:
            out += re.escape(pattern[i])
            i += 1
    return re.compile(out + r"\Z")


def path_matches(patterns: list[str], path: str) -> bool:
    """GitHub Actions paths-filter order: later `!pattern` negations exclude earlier matches."""
    matched = False
    for pattern in patterns:
        if pattern.startswith("!"):
            if matched and glob_re(pattern[1:]).match(path):
                matched = False
        elif glob_re(pattern).match(path):
            matched = True
    return matched


def groups_for(files: list[str]) -> list[str]:
    return [name for name, group in GROUPS.items()
            if any(path_matches([*group.paths, *group.local_paths], f) for f in files)]


def git(*args: str) -> str:
    return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip()


# A changed line of a `--unified=0` diff that only rewrites the `version:` line of
# pubspec.yaml. The bump happens at merge time on develop (#1167), so such a hunk
# must not put pubspec.yaml in scope for any suite (mirrors dep_impact.py, which
# never matches the top-level `version:` line as a dependency).
VERSION_LINE_RE = re.compile(r"^[+-]version:[ \t]*\d+\.\d+\.\d+\+\d+[ \t]*$")


def pubspec_version_only(diff_text: str) -> bool:
    """True when every changed line of [diff_text] is a `version:` line (#1167)."""
    changed = [line for line in diff_text.splitlines()
               if line[:1] in ("+", "-") and not line.startswith(("+++", "---"))]
    return bool(changed) and all(VERSION_LINE_RE.match(line) for line in changed)


def pubspec_diff(base: str, head: str, three_dot: bool = True) -> str:
    """The `--unified=0` pubspec.yaml diff between [base] and [head]."""
    revision_range = f"{base}...{head}" if three_dot else f"{base}..{head}"
    return subprocess.run(
        ["git", "diff", "--unified=0", revision_range, "--", "pubspec.yaml"],
        cwd=ROOT, capture_output=True, text=True, check=True,
    ).stdout


def drop_version_only_pubspec(files: list[str], diff_text: str) -> list[str]:
    """Remove pubspec.yaml from [files] when its diff is version-only (#1167)."""
    if "pubspec.yaml" in files and pubspec_version_only(diff_text):
        return [f for f in files if f != "pubspec.yaml"]
    return files


def changed_files(base: str) -> list[str]:
    merge_base = git("merge-base", base, "HEAD")
    # NUL-delimited output: Git's default quoting would turn a path like
    # `assets/café.png` into a quoted escape sequence no path filter can match.
    committed_raw = subprocess.run(
        ["git", "diff", "--name-only", "-z", merge_base, "HEAD"],
        cwd=ROOT, capture_output=True, check=True,
    ).stdout
    committed = [os.fsdecode(path) for path in committed_raw.split(b"\0") if path]
    status_raw = subprocess.run(
        ["git", "status", "--porcelain", "-z"],
        cwd=ROOT, capture_output=True, check=True,
    ).stdout
    entries = [os.fsdecode(entry) for entry in status_raw.split(b"\0") if entry]
    dirty: list[str] = []
    index = 0
    while index < len(entries):
        entry = entries[index]
        dirty.append(entry[3:])
        # With -z a rename or copy is two NUL entries: `XY <new>` then `<old>`;
        # skip the original path so only the destination counts as changed.
        index += 2 if "R" in entry[:2] or "C" in entry[:2] else 1
    files = sorted(set(committed + dirty))
    # A committed version-only pubspec.yaml hunk (the merge-time bump, #1167) is
    # not a scope change; an uncommitted pubspec.yaml edit stays in scope.
    if "pubspec.yaml" in committed:
        files = drop_version_only_pubspec(files, pubspec_diff(merge_base, "HEAD", three_dot=False))
    return files


def ci_flutter_version() -> str | None:
    match = re.search(r"flutter-version:\s*([\d.]+)", (ROOT / DART_WORKFLOW).read_text())
    return match.group(1) if match else None


def local_flutter_version(flutter: str = "flutter") -> str | None:
    try:
        out = subprocess.run([flutter, "--version", "--machine"], cwd=ROOT, capture_output=True, text=True, timeout=600)
        return json.loads(out.stdout[out.stdout.index("{"):]).get("frameworkVersion")
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return None


def pinned_flutter_bin(version: str) -> Path:
    """Flutter at CI's pinned version, cloned once per machine and shared by worktrees."""
    cache = Path(os.environ.get("LOCAL_CI_FLUTTER_CACHE")
                 or Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "foodsavr-local-ci")
    sdk = cache / f"flutter-{version}"
    cache.mkdir(parents=True, exist_ok=True)
    with open(cache / f"flutter-{version}.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not (sdk / "bin/flutter").exists():
            print(f"local-ci: installing Flutter {version} into {sdk} (once per machine)", flush=True)
            subprocess.run(["git", "clone", "-q", "--depth", "1", "--branch", version,
                            "https://github.com/flutter/flutter.git", str(sdk)], check=True)
        if local_flutter_version(str(sdk / "bin/flutter")) != version:
            raise RuntimeError(f"{sdk} does not report Flutter {version}")
    return sdk / "bin"


def docs_python() -> str:
    """Interpreter with the pinned docs tools; a cached venv when not installed."""
    if os.environ.get("LOCAL_CI_PYTHON"):
        return os.environ["LOCAL_CI_PYTHON"]
    if subprocess.run([sys.executable, "-c", "import mkdocs, material"], capture_output=True).returncode == 0:
        return sys.executable
    requirements = ROOT / "scripts/docs/requirements.txt"
    venv = STATE / "docs-venv"
    stamp = venv / "requirements.sha256"
    digest = hashlib.sha256(requirements.read_bytes()).hexdigest()
    python = venv / "bin/python"
    if not (python.exists() and stamp.exists() and stamp.read_text() == digest):
        subprocess.run([sys.executable, "-m", "venv", "--clear", str(venv)], check=True, capture_output=True)
        subprocess.run([str(python), "-m", "pip", "install", "-q", "-r", str(requirements)], check=True, capture_output=True)
        stamp.write_text(digest)
    return str(python)


# CI writes these from secrets / `touch`; locally they may be absent.
CI_FILES = {"assets/.env": ""}
RESTORED = ["analysis_options.yaml", "pubspec.lock"]


@dataclass
class Result:
    group: str
    status: str  # PASS | FAIL | SKIP | CACHED
    detail: str = ""
    seconds: float = 0.0
    output: str = ""


def precheck(name: str) -> str | None:
    """Return a skip reason when this machine cannot mirror the group."""
    if name == "dart":
        if not shutil.which("flutter") and not ci_flutter_version():
            return "flutter not on PATH and no CI Flutter version is pinned"
        options = ROOT / "lib/firebase_options.dart"
        if options.is_symlink() and not options.exists():
            return "lib/firebase_options.dart is a dangling symlink"
        if not options.exists() or "DefaultFirebaseOptions" not in options.read_text(errors="replace"):
            return "lib/firebase_options.dart is missing or invalid (restore it from git)"
        for rel in CI_FILES:
            if (ROOT / rel).is_symlink() and not (ROOT / rel).exists():
                return f"{rel} is a dangling symlink"
    if name == "release" and not shutil.which("node"):
        return "node not installed"
    if name == "workflows" and not shutil.which("actionlint"):
        return "actionlint not installed"
    return None


def dart_environment(env: dict[str, str]) -> None:
    local, ci = local_flutter_version(), ci_flutter_version()
    if ci and local != ci:
        env["PATH"] = f"{pinned_flutter_bin(ci)}{os.pathsep}{env['PATH']}"


@contextmanager
def dart_workspace():
    # Flutter pub get rewrites these. Restore analysis options before analyzing.
    snapshot = {rel: (ROOT / rel).read_bytes() for rel in RESTORED if (ROOT / rel).exists()}
    created = []
    try:
        for rel, contents in CI_FILES.items():
            path = ROOT / rel
            if not path.exists():
                path.write_text(contents)
                created.append(path)
        yield snapshot
    finally:
        for path in created:
            path.unlink(missing_ok=True)
        for rel, data in snapshot.items():
            path = ROOT / rel
            if not path.exists() or path.read_bytes() != data:
                path.write_bytes(data)


def run_group(name: str, stream: bool) -> Result:
    start = time.monotonic()
    reason = precheck(name)
    if reason:
        return Result(name, "SKIP", reason)
    group = GROUPS[name]
    env = {**os.environ, **group.env}
    commands = group.commands
    if name == "docs":
        try:
            python = docs_python()
        except subprocess.CalledProcessError as error:
            return Result(name, "SKIP", f"cannot install docs tools: {(error.stderr or b'')[-200:]!r}")
        commands = [[python if part == "{python}" else part for part in cmd] for cmd in commands]
    if name == "dart":
        try:
            dart_environment(env)
        except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
            return Result(name, "SKIP", f"pinned Flutter SDK unavailable: {error}")
        with dart_workspace() as snapshot:
            return run_commands(commands, env, stream, start, name, snapshot)
    if name == "workflows":
        commands = [["actionlint", *changed_workflows]] if changed_workflows else commands
    return run_commands(commands, env, stream, start, name, {})


def run_commands(commands: list[list[str]], env: dict[str, str], stream: bool, start: float, name: str,
                 snapshot: dict[str, bytes]) -> Result:
    log: list[str] = []
    for cmd in commands:
        selects = cmd[-1] == "scripts/ci/select_tests.dart"
        out = subprocess.run(cmd, cwd=ROOT, env=env, text=True,
                             stdout=None if stream and not selects else subprocess.PIPE, stderr=subprocess.STDOUT)
        text = out.stdout or ""
        if stream and selects:
            print(text, end="", flush=True)
        log.append(f"$ {' '.join(cmd)}\n{text}")
        if out.returncode != 0:
            return Result(name, "FAIL", f"{' '.join(cmd)} (exit {out.returncode})",
                          time.monotonic() - start, "".join(log))
        if cmd == ["flutter", "pub", "get"] and "analysis_options.yaml" in snapshot:
            (ROOT / "analysis_options.yaml").write_bytes(snapshot["analysis_options.yaml"])
        if selects:
            match = re.search(r"^files=(.*)$", text, re.MULTILINE)
            env["SELECTED_FILES"] = match.group(1) if match else "ALL"
    return Result(name, "PASS", "", time.monotonic() - start)


changed_workflows: list[str] = []


def cache_key(name: str) -> Path | None:
    if git("status", "--porcelain"):
        return None
    return STATE / f"pass-{name}-{git('rev-parse', 'HEAD^{tree}')}"


# Changes that can break the shaped artifacts or the registry anchors (ADR 0004).
SHAPE_PATHS = ["lib/models/**", "packages/core/lib/**", "packages/foodsavr_deploy/lib/src/model/**",
               "specs/schemas/**", "specs/registries/**", "scripts/ci/check_shape_sync.dart",
               "deploy/remote-config/**"]


# Changes that can add a service-locator lookup outside the composition roots (#593).
DI_ROOT_PATHS = ["lib/**", "scripts/ci/check_di_roots.dart", "scripts/ci/di_roots_baseline.txt"]


def pre_push_commands(files: list[str]) -> list[tuple[str, list[str]]]:
    """Fast static checks for the changed files, as (check name, command)."""
    if not files:
        return []
    existing = [f for f in files if (ROOT / f).is_file()]
    checks: list[tuple[str, list[str]]] = [("logs", ["python3", "scripts/agents/check_logs.py"])]
    if python := [f for f in existing if f.endswith(".py")]:
        checks.append(("python", ["python3", "-m", "py_compile", *python]))
    if workflows := [f for f in existing if path_matches([".github/workflows/*.yml", ".github/workflows/*.yaml"], f)]:
        checks.append(("actionlint", ["actionlint", *workflows]))
    if dart := [f for f in existing if f.endswith(".dart")]:
        checks.append(("format", ["dart", "format", "--output=none", "--set-exit-if-changed", *dart]))
    # A deleted Dart file counts too: it can drop translation keys or a registry anchor.
    deleted_dart = any(f.endswith(".dart") and not (ROOT / f).exists() for f in files)
    if any(f.endswith(".dart") or f.startswith("assets/translations/") for f in files):
        checks.append(("localization", ["dart", "run", "scripts/locale/check_localizations.dart"]))
    if deleted_dart or any(path_matches(SHAPE_PATHS, f) for f in files):
        checks.append(("shape-sync", ["dart", "run", "scripts/ci/check_shape_sync.dart"]))
    if deleted_dart or any(path_matches(DI_ROOT_PATHS, f) for f in files):
        checks.append(("di-roots", ["dart", "run", "scripts/ci/check_di_roots.dart"]))
    if artifacts := [f for f in files if f.endswith((".apk", ".aab")) or f.startswith("artifacts/")]:
        checks.append(("no-build-artifacts", ["python3", "scripts/ci/check_no_build_artifacts.py", *artifacts]))
    return checks


def run_fast_check(name: str, command: list[str]) -> Result:
    start = time.monotonic()
    env = {**os.environ, "PYTHONPYCACHEPREFIX": str(STATE / "pycache")}
    if command[0] == "actionlint" and not shutil.which("actionlint"):
        return Result(name, "SKIP", "actionlint not installed")
    if command[0] != "dart":
        return run_commands([command], env, False, start, name, {})
    if not ci_flutter_version() and not shutil.which("dart"):
        return Result(name, "SKIP", "dart not on PATH and no CI Flutter version is pinned")
    try:
        dart_environment(env)
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        return Result(name, "SKIP", f"pinned Flutter SDK unavailable: {error}")
    commands = [command]
    # `dart run` needs resolved packages; only a fresh worktree pays for this once.
    if command[1] == "run" and not (ROOT / ".dart_tool/package_config.json").exists():
        commands.insert(0, ["flutter", "pub", "get"])
    with dart_workspace() as snapshot:
        return run_commands(commands, env, False, start, name, snapshot)


def report(results: list[Result]) -> None:
    for r in results:
        print(f"  {r.group:<14}{r.status:<7}{f'{r.seconds:5.1f}s ' if r.seconds else ''}{r.detail}")
    for r in results:
        if r.status == "FAIL" and r.output:
            print(f"\n--- {r.group} ---\n" + "\n".join(r.output.splitlines()[-60:]))


def pre_push(base: str, list_only: bool) -> int:
    try:
        files = changed_files(base)
    except subprocess.CalledProcessError:
        print(f"local-ci: {base} not found; checking every tracked file")
        files = git("ls-files").splitlines()
    checks = pre_push_commands(files)
    print(f"local-ci pre-push: {len(files)} changed file(s) vs {base}; "
          f"checks: {', '.join(['clean', *(name for name, _ in checks)])}")
    if list_only:
        return 0
    # Read before any check runs: the checks see the working tree, so it must match HEAD.
    dirty = git("status", "--porcelain")
    results = [Result("clean", "FAIL", "commit or remove uncommitted and untracked files", output=dirty)
               if dirty else Result("clean", "PASS")]
    STATE.mkdir(parents=True, exist_ok=True)
    results += [run_fast_check(name, command) for name, command in checks]
    report(results)
    print("Left to PR CI: build_runner, full analyze, docs build, test suites "
          "(affected tests: python3 scripts/ci/relevant_tests.py --run)")
    return 1 if any(r.status == "FAIL" for r in results) else 0


def pushes_only_deletions(stdin: str) -> bool:
    lines = [line.split() for line in stdin.splitlines() if line.strip()]
    return bool(lines) and all(len(p) == 4 and set(p[1]) == {"0"} for p in lines)


def main(argv: list[str] | None = None) -> int:
    global changed_workflows
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--group", action="append", choices=sorted(GROUPS), help="run these groups (CI uses this)")
    parser.add_argument("--flutter-bin", action="store_true", help="print the Flutter executable matching CI")
    parser.add_argument("--all", action="store_true", help="run every group")
    parser.add_argument("--staged", action="store_true",
                        help="run only the groups (among --group, if given) that the staged files touch")
    parser.add_argument("--base", default=os.environ.get("LOCAL_CI_BASE", "origin/develop"))
    parser.add_argument("--list", action="store_true", help="print the plan without running")
    parser.add_argument("--no-cache", action="store_true")
    parser.add_argument("--pre-push", action="store_true",
                        help="git pre-push hook mode: fast change-scoped static checks only")
    parser.add_argument("--ci-filters", nargs=2, metavar=("BASE", "HEAD"),
                        help="print name=true|false for each pull-request.yml suite filter over BASE...HEAD "
                             "(all true when BASE is empty, all zeros or unknown)")
    parser.add_argument("--release-filters", nargs=2, metavar=("BEFORE", "HEAD"),
                        help="the same for the release.yml push operations")
    args = parser.parse_args(argv)
    if args.ci_filters or args.release_filters:
        base, head = args.ci_filters or args.release_filters
        decide = ci_filters if args.ci_filters else release_filters
        try:
            if not base.strip("0"):
                raise subprocess.CalledProcessError(1, "git")  # new branch: no previous commit
            git("rev-parse", "--verify", "--quiet", f"{base}^{{commit}}")
            files = git("diff", "--name-only", "--no-renames", f"{base}...{head}").splitlines()
            # A version-only pubspec.yaml hunk (the merge-time bump, #1167) puts no suite in scope.
            decisions = decide(drop_version_only_pubspec(files, pubspec_diff(base, head)))
        except subprocess.CalledProcessError:
            # Unknown base: every suite is in scope.
            decisions = {name: True for name in decide([])}
        for name, value in decisions.items():
            print(f"{name}={str(value).lower()}")
        return 0
    if args.flutter_bin:
        env = dict(os.environ)
        try:
            with redirect_stdout(sys.stderr):
                dart_environment(env)
        except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
            parser.exit(1, f"Flutter setup failed: {error}\n")
        flutter = shutil.which("flutter", path=env["PATH"])
        if flutter is None:
            parser.exit(1, "Flutter executable not found\n")
        print(flutter)
        return 0
    if args.pre_push:
        if not sys.stdin.isatty() and pushes_only_deletions(sys.stdin.read()):
            return 0
        return pre_push(args.base, args.list)
    files: list[str] = []
    if args.staged:
        files = git("diff", "--cached", "--name-only", "--no-renames").splitlines()
        names = [name for name in groups_for(files) if not args.group or name in args.group]
    elif args.group:
        names = args.group
    elif args.all:
        names = list(GROUPS)
    else:
        try:
            files = changed_files(args.base)
        except subprocess.CalledProcessError:
            print(f"local-ci: {args.base} not found; running every group")
            names = list(GROUPS)
        else:
            names = groups_for(files)
    changed_workflows = [f for f in files if glob_re(".github/workflows/**").match(f) and (ROOT / f).exists()]
    source = "the index" if args.staged else args.base
    print(f"local-ci: {len(files)} changed file(s) vs {source}; groups: {', '.join(names) or 'none'}")
    if args.list or not names:
        return 0
    STATE.mkdir(parents=True, exist_ok=True)
    results: list[Result] = []
    todo: list[str] = []
    for name in names:
        key = None if args.no_cache else cache_key(name)
        if key and key.exists():
            results.append(Result(name, "CACHED", "passed on this tree"))
        else:
            todo.append(name)
    # Live output only in CI logs; locally print the failing tail instead.
    stream = len(todo) == 1 and os.environ.get("GITHUB_ACTIONS") == "true"
    with ThreadPoolExecutor(max_workers=max(len(todo), 1)) as pool:
        for result in pool.map(lambda n: run_group(n, stream), todo):
            results.append(result)
            if result.status == "PASS" and (key := cache_key(result.group)):
                key.touch()
    report(results)
    print(f"CI only: {CI_ONLY}")
    # A requested group (CI) must actually run; pre-push tolerates missing local tools.
    failing = {"FAIL", "SKIP"} if args.group else {"FAIL"}
    return 1 if any(r.status in failing for r in results) else 0


if __name__ == "__main__":
    sys.exit(main())
