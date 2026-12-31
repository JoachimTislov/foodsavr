"""Command handlers for the unified FoodSavr developer CLI."""

from __future__ import annotations

import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

from checks import run_check_pipeline, run_clean, run_selected_tests
from common import (
    capture_cmd,
    current_branch,
    ensure_deps,
    firebase_define_flags,
    is_interactive_tty,
    resolve_github_repo,
    run_cmd,
)
from emulators import AUTH_PORT, FIRESTORE_PORT, open_emulator_ui, start_emulators, stop_emulators
from linkmap import handle_linkmap

FIREBASE_TOOLS = os.environ.get("FIREBASE_TOOLS", "firebase-tools@15")
_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")

# Companion text-mode app CLI discovery candidates (relative to repo root).
APP_CLI_MANIFEST = ".agents/cli/app.json"
APP_CLI_DART_CANDIDATES = (
    "packages/foodsavr_cli/bin/foodsavr.dart",
    "bin/foodsavr_app.dart",
    "tool/foodsavr_cli/main.dart",
)


def _should_apply(args: Any) -> bool:
    """Global mutation rule: --dry-run always wins; otherwise require --apply or --yes."""
    if getattr(args, "dry_run", False):
        return False
    return bool(getattr(args, "apply", False) or getattr(args, "yes", False))


# ---------------------------------------------------------------------------
# 1. setup
# ---------------------------------------------------------------------------


def handle_setup(args: Any, root: Path) -> int:
    action = getattr(args, "setup_action", None)
    if action is None:
        if getattr(args, "list", False):
            cmd = [sys.executable, "scripts/setup/setupctl.py", "wizard", "--list"]
            if getattr(args, "profile", None):
                cmd.extend(["--profile", args.profile])
            if getattr(args, "repo", None):
                cmd.extend(["--repo", args.repo])
            return run_cmd(cmd, root=root)
        if not is_interactive_tty():
            print(
                "setup: interactive wizard requires a TTY. Pass `--list`, or a subcommand "
                "(probe, plan, verify, scaffold, hooks, secrets, infra, knowledge, ...). "
                "Run `./foodsavr setup --help` for usage.",
                file=sys.stderr,
            )
            return 2
        cmd = [sys.executable, "scripts/setup/setupctl.py", "wizard"]
        if getattr(args, "profile", None):
            cmd.extend(["--profile", args.profile])
        if getattr(args, "repo", None):
            cmd.extend(["--repo", args.repo])
        return run_cmd(cmd, root=root)

    if action == "wizard":
        cmd = [sys.executable, "scripts/setup/setupctl.py", "wizard"]
        if args.list:
            cmd.append("--list")
        if args.profile:
            cmd.extend(["--profile", args.profile])
        if args.repo:
            cmd.extend(["--repo", args.repo])
        return run_cmd(cmd, root=root)

    if action == "probe":
        cmd = [sys.executable, "scripts/setup/setupctl.py", "probe"]
        if args.repo:
            cmd.extend(["--repo", args.repo])
        if args.offline:
            cmd.append("--offline")
        if args.json:
            cmd.extend(["-o", "json"])
        return run_cmd(cmd, root=root)

    if action == "plan":
        cmd = [sys.executable, "scripts/setup/setupctl.py", "plan", "--profile", args.profile]
        if args.topology:
            cmd.extend(["--topology", args.topology])
        if args.firebase_plan:
            cmd.extend(["--firebase-plan", args.firebase_plan])
        if args.repo:
            cmd.extend(["--repo", args.repo])
        if args.write_dir:
            cmd.extend(["--write-dir", args.write_dir])
        if args.offline:
            cmd.append("--offline")
        if args.json:
            cmd.extend(["-o", "json"])
        return run_cmd(cmd, root=root)

    if action == "verify":
        cmd = [sys.executable, "scripts/setup/setupctl.py", "verify", "--profile", args.profile]
        if args.topology:
            cmd.extend(["--topology", args.topology])
        if args.repo:
            cmd.extend(["--repo", args.repo])
        if args.offline:
            cmd.append("--offline")
        if args.json:
            cmd.extend(["-o", "json"])
        return run_cmd(cmd, root=root)

    if action == "scaffold":
        cmd = [sys.executable, "scripts/setup/setupctl.py", "scaffold-local", "--profile", args.profile]
        if args.topology:
            cmd.extend(["--topology", args.topology])
        if args.repo:
            cmd.extend(["--repo", args.repo])
        if args.force:
            cmd.append("--force")
        if args.json:
            cmd.extend(["-o", "json"])
        return run_cmd(cmd, root=root)

    if action == "hooks":
        code = run_cmd(["git", "config", "core.hooksPath", ".githooks"], root=root)
        if code == 0:
            print(
                "hooks installed: prepare-commit-msg stamps Agent-Session (an agent session fails "
                "the commit, including amend, when it cannot); pre-push rejects a trailer-less agent "
                "tip, then runs fast checks (scripts/ci/local_ci.py --pre-push); post-checkout "
                "ensures Repowise in new worktrees (T3 and ./foodsavr work worktree)."
            )
            print(
                "clones without hooks (for example a /tmp rebase) should run: "
                "./foodsavr setup hooks    or    ./foodsavr agents check-push"
            )
        return code

    if action in {"fork", "branches", "event-policy", "enable-actions"}:
        mapping = {
            "fork": "fork",
            "branches": "ensure-branches",
            "event-policy": "apply-event-policy",
            "enable-actions": "enable-actions",
        }
        cmd = [sys.executable, "scripts/setup/setupctl.py", mapping[action]]
        if action == "fork" and args.upstream:
            cmd.extend(["--upstream", args.upstream])
        if action != "fork" and args.repo:
            cmd.extend(["--repo", args.repo])
        if action == "branches" and args.topology:
            cmd.extend(["--topology", args.topology])
        if args.dry_run:
            cmd.append("--dry-run")
        if args.yes or (args.apply and not args.dry_run):
            cmd.append("--yes")
        if args.json:
            cmd.extend(["-o", "json"])
        return run_cmd(cmd, root=root)

    if action == "secrets":
        cmd = [sys.executable, "scripts/secrets/rotate.py"]
        has_target = bool(args.names or args.group or args.low_effort)
        if args.list or not has_target:
            cmd.append("--list")
            return run_cmd(cmd, root=root)
        if not _should_apply(args):
            cmd.append("--dry-run")
        if args.yes:
            cmd.append("--yes")
        if args.repo:
            cmd.extend(["--repo", args.repo])
        if args.low_effort:
            cmd.append("--low-effort")
        for grp in args.group or []:
            cmd.extend(["--group", grp])
        for sink in args.sink or []:
            cmd.extend(["--sink", sink])
        for sink in args.only_sink or []:
            cmd.extend(["--only-sink", sink])
        cmd.extend(args.names)
        return run_cmd(cmd, root=root)

    if action == "infra":
        mode = "apply" if _should_apply(args) else "plan"
        env = dict(os.environ)
        if args.repo:
            env["GITHUB_REPOSITORY"] = args.repo
        if args.target == "github":
            return run_cmd(["bash", "scripts/infra/apply-github.sh", mode], root=root, env=env)
        if args.env:
            env["ENV"] = args.env
        if args.app_check:
            env["APP_CHECK_ENFORCEMENT"] = args.app_check
        return run_cmd(["bash", "scripts/infra/apply.sh", mode], root=root, env=env)

    if action == "social-auth":
        cmd = ["bash", "scripts/setup/social_auth.sh"]
        if args.check:
            cmd.append("--check")
        return run_cmd(cmd, root=root)

    if action == "router":
        if args.matrix:
            return run_cmd(["scripts/agents/agentctl", "router", "matrix"], root=root)
        cmd = ["bash", "scripts/setup/agent_router.sh"]
        if args.check:
            cmd.append("--check")
        return run_cmd(cmd, root=root)

    if action == "monitoring":
        return run_cmd(["bash", "scripts/setup/monitoring.sh"], root=root)

    if action == "knowledge":
        sub = args.knowledge_action
        if sub == "setup":
            return run_cmd([sys.executable, "scripts/setup/repowise_tool.py", "setup"], root=root)
        if sub == "check":
            return run_cmd([sys.executable, "scripts/setup/repowise_tool.py", "check"], root=root)
        code = run_cmd(["scripts/agents/agentctl", "knowledge", "rebuild"], root=root)
        if code != 0:
            return code
        return run_cmd([sys.executable, "scripts/setup/repowise_tool.py", "refresh"], root=root)

    print(f"error: unknown setup subcommand: {action}", file=sys.stderr)
    return 2


# ---------------------------------------------------------------------------
# 2. run
# ---------------------------------------------------------------------------


def _build_web_bundle(root: Path, base_href: str) -> int:
    """Release web build plus the per-build stamp and landing config."""
    print(f"Building web (base-href {base_href})...")
    code = run_cmd(["flutter", "create", ".", "--platforms", "web"], root=root)
    if code != 0:
        return code
    fb_proc = capture_cmd([sys.executable, "scripts/firebase_options.py", "flags"], root=root)
    fb_flags = shlex.split(fb_proc.stdout.strip()) if fb_proc.returncode == 0 and fb_proc.stdout.strip() else []
    code = run_cmd(["flutter", "build", "web", "--release", "--base-href", base_href, *fb_flags], root=root)
    if code != 0:
        return code
    code = run_cmd([sys.executable, "scripts/web/deploy_web.py", "stamp"], root=root)
    if code != 0:
        return code
    if (root / "build/web/about").is_dir():
        code = run_cmd(
            [sys.executable, "scripts/web/write_landing_config.py", "build/web/about/config.js"],
            root=root,
        )
        if code != 0:
            return code
    return 0


def handle_run(args: Any, root: Path) -> int:
    action = getattr(args, "run_action", None)
    if action is None:
        print("Usage: ./foodsavr run <dev|chrome|web|widgetbook|build|install|deps|emulators|seed|version-bump>", file=sys.stderr)
        return 2

    if action == "deps":
        return ensure_deps(root)

    if action == "dev":
        code = ensure_deps(root)
        if code != 0:
            return code
        if not args.prod and not args.no_emulators:
            code = start_emulators(root)
            if code != 0:
                return code
        flavor = "production" if args.prod else "development"
        cmd = ["flutter", "run", "--no-pub", *firebase_define_flags(root), "--flavor", flavor]
        if args.device:
            cmd.extend(["-d", args.device])
        return run_cmd(cmd, root=root)

    if action == "chrome":
        code = ensure_deps(root)
        if code != 0:
            return code
        if not args.prod:
            code = start_emulators(root)
            if code != 0:
                return code
            print(
                "First launch on an empty emulator can stay on the loading screen. "
                "Reload the tab once; see doc/local-web.md."
            )
            cmd = ["flutter", "run", "--no-pub", *firebase_define_flags(root), "-d", "chrome"]
        else:
            cmd = ["flutter", "run", "--no-pub", *firebase_define_flags(root), "-d", "chrome", "--flavor", "production"]
        return run_cmd(cmd, root=root)

    if action == "widgetbook":
        code = ensure_deps(root)
        if code != 0:
            return code
        sha = capture_cmd(["git", "rev-parse", "HEAD"], root=root).stdout.strip() or "unknown"
        return run_cmd(
            [
                "flutter", "run", "-t", "tool/widgetbook/main.dart", "-d", "chrome",
                "--dart-define=WIDGETBOOK_CHANNEL=develop",
                f"--dart-define=WIDGETBOOK_SHA={sha}",
            ],
            root=root,
        )

    if action == "install":
        flavor = "production" if args.prod else "development"
        return run_cmd(["flutter", "install", "--flavor", flavor], root=root)

    if action == "build":
        target = args.build_target
        if target == "code":
            if args.watch:
                return run_cmd(["dart", "run", "build_runner", "watch", "-d"], root=root)
            return run_cmd(["dart", "run", "build_runner", "build", "--delete-conflicting-outputs"], root=root)
        if target == "apk":
            code = ensure_deps(root)
            if code != 0:
                return code
            flavor = "production" if args.release else "development"
            mode = "--release" if args.release else "--debug"
            return run_cmd(["flutter", "build", "apk", *firebase_define_flags(root), "--flavor", flavor, mode], root=root)
        if target == "web":
            code = ensure_deps(root)
            if code != 0:
                return code
            code = _build_web_bundle(root, args.base_href or "/")
            if code != 0:
                return code
            if args.serve:
                print(f"Serving build/web at http://localhost:{args.port} ...")
                return run_cmd([sys.executable, "-m", "http.server", str(args.port)], cwd=root / "build/web")
            return 0

    if action == "web":
        # Golden path for local web verification and E2E (#930 item 27): one
        # command starts the emulators, builds the release web bundle, and
        # serves it, then prints the exact Playwright invocation. The broader
        # CLI entry points belong to #696.
        code = ensure_deps(root)
        if code != 0:
            return code
        code = start_emulators(root)
        if code != 0:
            return code
        code = _build_web_bundle(root, args.base_href or "/")
        if code != 0:
            return code
        port = args.port
        print(f"Serving build/web at http://localhost:{port} ...")
        print("Run the E2E suite against this build in another terminal:")
        print(
            f"  (cd test/e2e && BASE_URL=http://localhost:{port} "
            f"FIREBASE_AUTH_EMULATOR_HOST=localhost:{AUTH_PORT} "
            f"FIREBASE_FIRESTORE_EMULATOR_HOST=localhost:{FIRESTORE_PORT} "
            "npx playwright test --project=smoke)"
        )
        return run_cmd([sys.executable, "-m", "http.server", str(port)], cwd=root / "build/web")

    if action == "emulators":
        sub = args.emulators_action
        if sub == "start":
            return start_emulators(root)
        if sub == "stop":
            return stop_emulators()
        if sub == "ui":
            return open_emulator_ui()

    if action == "seed":
        if args.remote_config:
            cmd = ["dart", "run", "scripts/seed_database.dart"]
            if not _should_apply(args):
                print(f"[dry-run] SEED_CONFIG_FILE={args.remote_config} $ {shlex.join(cmd)}")
                print("Pass --apply to seed the remote database.")
                return 0
            env = {**os.environ, "SEED_CONFIG_FILE": args.remote_config}
            print(f"Seeding remote database using config: {args.remote_config}...")
            return run_cmd(cmd, root=root, env=env)
        code = start_emulators(root)
        if code != 0:
            return code
        print("Seeding local emulator data using standalone seeder...")
        return run_cmd(["dart", "run", "scripts/seed_database.dart"], root=root)

    if action == "version-bump":
        cmd = ["dart", "run", "scripts/version/bump_version.dart", args.part]
        if args.file:
            cmd.append(f"--file={args.file}")
        if not _should_apply(args):
            cmd.append("--dry-run")
        return run_cmd(cmd, root=root)

    print(f"error: unknown run subcommand: {action}", file=sys.stderr)
    return 2


# ---------------------------------------------------------------------------
# 3. check
# ---------------------------------------------------------------------------


def handle_check(args: Any, root: Path) -> int:
    action = getattr(args, "check_action", None)
    if action is None:
        return run_check_pipeline(root, no_cache=args.no_cache)

    if action == "ci":
        cmd = [sys.executable, "scripts/ci/local_ci.py"]
        for group in args.group or []:
            cmd.extend(["--group", group])
        if args.all:
            cmd.append("--all")
        if args.staged:
            cmd.append("--staged")
        if args.base:
            cmd.extend(["--base", args.base])
        if args.list:
            cmd.append("--list")
        if args.no_cache:
            cmd.append("--no-cache")
        if args.pre_push:
            cmd.append("--pre-push")
        return run_cmd(cmd, root=root)

    if action == "analyze":
        code = ensure_deps(root)
        if code != 0:
            return code
        print("Running Flutter analyze...")
        return run_cmd(["flutter", "analyze", "--fatal-infos", "--fatal-warnings", "--no-pub"], root=root)

    if action == "format":
        cmd = ["dart", "format"]
        if args.check:
            cmd.extend(["--output=none", "--set-exit-if-changed"])
        cmd.append(".")
        return run_cmd(cmd, root=root)

    if action == "fix":
        code = ensure_deps(root)
        if code != 0:
            return code
        print("Fixing Dart code issues...")
        return run_cmd(["dart", "fix", "--apply"], root=root)

    if action == "test":
        return run_selected_tests(root, force_all=args.all, relevant=args.relevant)

    if action == "rules":
        code = start_emulators(root)
        if code != 0:
            return code
        print("Running Firestore security rules unit tests...")
        rules_dir = root / "firestore-rules"
        code = run_cmd(["npm", "ci"], cwd=rules_dir)
        if code != 0:
            return code
        return run_cmd(["npx", "jest", "--ci"], cwd=rules_dir)

    if action == "locales":
        sub = args.locales_action
        if sub == "list":
            pattern = re.compile(r"'[^']*'\.tr\(\)")
            for path in sorted((root / "lib").rglob("*.dart")):
                text = path.read_text(encoding="utf-8", errors="replace")
                for match in pattern.findall(text):
                    print(f"{path.relative_to(root).as_posix()}:{match}")
            return 0
        code = ensure_deps(root)
        if code != 0:
            return code
        script_map = {
            "check": "scripts/locale/check_localizations.dart",
            "clean": "scripts/locale/remove_unused_locales.dart",
            "generate": "scripts/locale/generate_localizations.dart",
        }
        return run_cmd(["dart", "run", script_map[sub]], root=root)

    if action == "shape-sync":
        code = ensure_deps(root)
        if code != 0:
            return code
        return run_cmd(["dart", "run", "scripts/ci/check_shape_sync.dart"], root=root)

    if action == "di-roots":
        code = ensure_deps(root)
        if code != 0:
            return code
        return run_cmd(["dart", "run", "scripts/ci/check_di_roots.dart"], root=root)

    if action == "domain-imports":
        code = ensure_deps(root)
        if code != 0:
            return code
        return run_cmd(["dart", "run", "scripts/ci/check_domain_imports.dart"], root=root)

    if action == "web-js":
        return run_cmd([sys.executable, "scripts/ci/check_web_js.py"], root=root)

    if action == "docs":
        return run_cmd([sys.executable, "scripts/ci/local_ci.py", "--group", "docs"], root=root)

    if action == "clean":
        return run_clean(root)

    print(f"error: unknown check subcommand: {action}", file=sys.stderr)
    return 2


# ---------------------------------------------------------------------------
# 4. work
# ---------------------------------------------------------------------------


def _run_preflight(root: Path) -> int:
    print("Running preflight sync checks...")
    code = run_cmd(["git", "fetch", "--quiet"], root=root)
    if code != 0:
        return code
    status = capture_cmd(["git", "status", "--porcelain"], root=root)
    if status.stdout.strip():
        print("Preflight failed: working tree is not clean.", file=sys.stderr)
        return 1
    upstream = capture_cmd(["git", "rev-parse", "--verify", "@{upstream}"], root=root)
    if upstream.returncode == 0:
        cherry = capture_cmd(["git", "cherry", "HEAD", "@{upstream}"], root=root)
        if any(line.startswith("+") for line in cherry.stdout.splitlines()):
            print("Preflight failed: upstream has commits missing locally. Pull/rebase first.", file=sys.stderr)
            return 1
    else:
        print("No upstream branch found, skipping behind check.")
    return 0


def handle_work(args: Any, root: Path) -> int:
    action = getattr(args, "work_action", None)
    if action is None:
        print(
            "Usage: ./foodsavr work <worktree|bisect|preflight|push|sync-pr|comments|linkmap>",
            file=sys.stderr,
        )
        return 2

    if action == "linkmap":
        return handle_linkmap(args, root)

    if action == "worktree":
        return run_cmd(
            ["bash", "scripts/create_worktree.sh", args.name, args.dir or "", args.task or ""],
            root=root,
        )

    if action == "bisect":
        extra = list(args.bisect_args)
        if extra and extra[0] == "--":
            extra = extra[1:]
        return run_cmd([sys.executable, "scripts/git_bisect.py", *extra], root=root)

    if action == "preflight":
        return _run_preflight(root)

    if action == "push":
        code = ensure_deps(root)
        if code != 0:
            return code
        code = _run_preflight(root)
        if code != 0:
            return code
        code = run_check_pipeline(root)
        if code != 0:
            return code
        dirty = capture_cmd(["git", "status", "--short"], root=root)
        if dirty.stdout.strip():
            print("Error: Uncommitted formatting or linting changes detected after './foodsavr check'.", file=sys.stderr)
            print("Please include these changes in your commit before pushing.", file=sys.stderr)
            return 1
        code = run_cmd(["scripts/agents/agentctl", "check-push"], root=root)
        if code != 0:
            print(
                "Push rejected: an agent session commit is missing a valid Agent-Session trailer.",
                file=sys.stderr,
            )
            return code
        print("Pushing to remote...")
        has_upstream = capture_cmd(
            ["git", "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"],
            root=root,
        ).returncode == 0
        if not has_upstream:
            branch = current_branch(root)
            return run_cmd(["git", "push", "-u", "origin", branch], root=root, dry_run=args.dry_run)
        return run_cmd(["git", "push", "--force-with-lease"], root=root, dry_run=args.dry_run)

    if action == "sync-pr":
        cmd = ["bash", "scripts/github/sync_pr_with_base.sh"]
        if args.pr:
            cmd.append(str(args.pr))
        return run_cmd(cmd, root=root)

    if action == "comments":
        sub = args.comments_action
        if sub == "active":
            cmd = ["bash", "scripts/github/get_active_comment.sh"]
            if args.refresh:
                cmd.append("--refresh")
            return run_cmd(cmd, root=root)
        if sub == "resolve-active":
            print("Resolving active PR review threads...")
            return run_cmd(["bash", "scripts/github/resolve_active_review_threads.sh"], root=root)
        if sub == "resolve-outdated":
            print("Resolving outdated PR review threads...")
            return run_cmd(["bash", "scripts/github/resolve_outdated_review_threads.sh"], root=root)
        if sub == "resolve-thread":
            return run_cmd(["bash", "scripts/github/resolve_thread_by_id.sh", *args.id], root=root)

    print(f"error: unknown work subcommand: {action}", file=sys.stderr)
    return 2


# ---------------------------------------------------------------------------
# 5. pr
# ---------------------------------------------------------------------------


def _gh_delete_variable(name: str, root: Path, *, repo: str | None = None, dry_run: bool = False) -> int:
    cmd = ["gh", "variable", "delete", name]
    if repo:
        cmd.extend(["--repo", repo])
    if dry_run:
        print(f"[dry-run] $ {shlex.join(cmd)}")
        return 0
    proc = capture_cmd(cmd, root=root)
    if proc.returncode == 0:
        return 0
    err = (proc.stderr or proc.stdout or "").strip()
    if re.search(r"HTTP 404|not found", err, re.IGNORECASE):
        print(f"{name} is already unset.")
        return 0
    if err:
        print(err, file=sys.stderr)
    return proc.returncode


def handle_pr(args: Any, root: Path) -> int:
    action = getattr(args, "pr_action", None)
    if action is None:
        print("Usage: ./foodsavr pr <merge|gate|validate|review|dispatch|auto-merge|agent-review|risk-bypass>", file=sys.stderr)
        return 2

    if action == "merge":
        cmd = [sys.executable, "scripts/github/manual_merge.py", "--pr", str(args.pr)]
        if args.repo:
            cmd.extend(["--repo", args.repo])
        if _should_apply(args):
            cmd.append("--apply")
        if args.override_review:
            cmd.append("--override-review")
            if args.reason:
                cmd.extend(["--reason", args.reason])
        return run_cmd(cmd, root=root)

    if action == "gate":
        try:
            repo = resolve_github_repo(root, args.repo)
        except RuntimeError as exc:
            print(f"error: {exc}", file=sys.stderr)
            return 1
        cmd = [sys.executable, "scripts/github/merge_gate.py", "--repo", repo]
        if _should_apply(args):
            cmd.append("--apply")
        if args.max_merges is not None:
            cmd.extend(["--max-merges", str(args.max_merges)])
        return run_cmd(cmd, root=root)

    if action == "validate":
        ref = args.ref or current_branch(root)
        return run_cmd(
            [sys.executable, "scripts/github/dispatch_workflow.py", "pull-request", "--ref", ref, "--input", "operation=validation"],
            root=root,
        )

    if action == "review":
        ref = args.ref or "develop"
        return run_cmd(
            [
                sys.executable, "scripts/github/dispatch_workflow.py", "agent-ops",
                "--ref", ref, "--input", "operation=review", "--input", f"pr={args.pr}",
            ],
            root=root,
        )

    if action == "dispatch":
        cmd = [sys.executable, "scripts/github/dispatch_workflow.py", args.workflow, "--ref", args.ref]
        for item in args.input or []:
            cmd.extend(["--input", item])
        return run_cmd(cmd, root=root)

    if action == "auto-merge":
        if args.mode == "on":
            cmd = ["gh", "variable", "set", "AUTO_MERGE", "--body", "true"]
            if args.repo:
                cmd.extend(["--repo", args.repo])
            code = run_cmd(cmd, root=root, dry_run=args.dry_run)
            if code == 0:
                print("auto-merge=on")
            return code
        cmd = ["gh", "variable", "set", "AUTO_MERGE", "--body", "false"]
        if args.repo:
            cmd.extend(["--repo", args.repo])
        code = run_cmd(cmd, root=root, dry_run=args.dry_run)
        if code != 0:
            return code
        try:
            repo = resolve_github_repo(root, args.repo)
        except RuntimeError as exc:
            if args.dry_run:
                repo = "<repo>"
            else:
                print(f"error: {exc}", file=sys.stderr)
                return 1
        code = run_cmd([sys.executable, "scripts/github/drain_merge_gate.py", "--repo", repo], root=root, dry_run=args.dry_run)
        if code == 0:
            print("auto-merge=off")
        return code

    if action == "agent-review":
        if args.mode == "on":
            cmd = ["gh", "variable", "set", "AGENT_REVIEW", "--body", "true"]
            if args.repo:
                cmd.extend(["--repo", args.repo])
            code = run_cmd(cmd, root=root, dry_run=args.dry_run)
        else:
            code = _gh_delete_variable("AGENT_REVIEW", root, repo=args.repo, dry_run=args.dry_run)
        if code == 0:
            print(f"agent-review={args.mode}")
        return code

    if action == "risk-bypass":
        if args.mode == "on":
            if args.severity not in {"low", "medium", "high", "all"} or not args.until or not _DATE_RE.fullmatch(args.until):
                print(
                    "Usage: ./foodsavr pr risk-bypass on --severity <low|medium|high|all> --until <YYYY-MM-DD> | off",
                    file=sys.stderr,
                )
                return 2
            cmd = ["gh", "variable", "set", "RISK_BYPASS", "--body", f"{args.severity};{args.until}"]
            if args.repo:
                cmd.extend(["--repo", args.repo])
            code = run_cmd(cmd, root=root, dry_run=args.dry_run)
        else:
            code = _gh_delete_variable("RISK_BYPASS", root, repo=args.repo, dry_run=args.dry_run)
        if code == 0:
            print(f"risk-bypass={args.mode}")
        return code

    print(f"error: unknown pr subcommand: {action}", file=sys.stderr)
    return 2


# ---------------------------------------------------------------------------
# 6. deploy
# ---------------------------------------------------------------------------


def _resolve_manifest_project_id(root: Path, env_name: str) -> str:
    deploy_pkg = root / "packages/foodsavr_deploy"
    pub = capture_cmd(["dart", "pub", "get"], cwd=deploy_pkg, timeout=60)
    if pub.returncode != 0:
        raise RuntimeError(f"dart pub get failed in packages/foodsavr_deploy: {pub.stderr.strip()}")
    proc = capture_cmd(["dart", "run", "bin/levels.dart", "env", "--env", env_name, "--format", "dotenv"], cwd=deploy_pkg, timeout=60)
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or f"Failed to resolve environment '{env_name}'")
    match = re.search(r"^PROJECT_ID='(.*)'$", proc.stdout, re.MULTILINE)
    project = match.group(1) if match else ""
    if not project:
        raise RuntimeError(f"Environment '{env_name}' has no Firebase project in deploy/instance.yaml")
    return project


def handle_deploy(args: Any, root: Path) -> int:
    action = getattr(args, "deploy_action", None)
    if action is None:
        print(
            "Usage: ./foodsavr deploy <web|rules|remote-config|promote|build-remote|release-candidate|android-apk|docs-publish|poll|monitor>",
            file=sys.stderr,
        )
        return 2

    if action == "web":
        cmd = [sys.executable, "scripts/web/deploy_web.py", "local", "--env", args.env, "--target", args.target]
        if args.channel:
            cmd.extend(["--channel", args.channel])
        if args.expires:
            cmd.extend(["--expires", args.expires])
        if args.branch:
            cmd.extend(["--branch", args.branch])
        if args.web_env_file:
            cmd.extend(["--web-env-file", args.web_env_file])
        if _should_apply(args):
            cmd.append("--yes")
        else:
            cmd.append("--plan")
        return run_cmd(cmd, root=root)

    if action == "rules":
        try:
            project = _resolve_manifest_project_id(root, args.env)
        except RuntimeError as exc:
            print(f"error: {exc}", file=sys.stderr)
            return 1
        deploy_cmd = ["npx", "-y", FIREBASE_TOOLS, "deploy", "--only", "firestore:rules", "--project", project]
        if not _should_apply(args):
            print(f"[dry-run] Would deploy firestore.rules to {project} ({args.env}): {shlex.join(deploy_cmd)}")
            print("Pass --apply to deploy Firestore rules.")
            return 0
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            shutil.copy2(root / "firestore.rules", tmp_path / "firestore.rules")
            (tmp_path / "firebase.json").write_text('{"firestore":{"rules":"firestore.rules"}}\n', encoding="utf-8")
            print(f"Deploying firestore.rules to {project} ({args.env})...")
            return run_cmd(deploy_cmd, cwd=tmp_path)

    if action == "remote-config":
        sub = args.rc_action
        if sub == "generate":
            return run_cmd(["dart", "run", "scripts/infra/generate_remote_config.dart"], root=root)
        mode = "apply" if _should_apply(args) else "plan"
        cmd = [sys.executable, "scripts/infra/publish_remote_config.py", mode, "--env", args.env]
        if args.project:
            cmd.extend(["--project", args.project])
        return run_cmd(cmd, root=root)

    if action == "promote":
        apply_flag = _should_apply(args)
        if args.dispatch:
            ref = args.ref or os.environ.get("WORKFLOW_REF", "develop")
            cmd = [
                sys.executable, "scripts/github/dispatch_workflow.py", "release", "--ref", ref,
                "--input", "operation=promote",
                "--input", f"promote_channel={args.channel}",
                "--input", f"promote_source={args.source or 'default'}",
                "--input", f"dry_run={'false' if apply_flag else 'true'}",
            ]
            return run_cmd(cmd, root=root)
        try:
            repo = resolve_github_repo(root, args.repo)
        except RuntimeError as exc:
            print(f"error: {exc}", file=sys.stderr)
            return 1
        topology = os.environ.get("RELEASE_TOPOLOGY", "")
        if not topology:
            var = capture_cmd(["gh", "variable", "get", "RELEASE_TOPOLOGY"], root=root)
            if var.returncode == 0:
                topology = var.stdout.strip()
        token_proc = capture_cmd(["gh", "auth", "token"], root=root)
        env = dict(os.environ)
        if token_proc.returncode == 0 and token_proc.stdout.strip():
            env["GH_TOKEN"] = token_proc.stdout.strip()
        cmd = [sys.executable, "scripts/github/promote_release.py", "--repo", repo, "--target-branch", args.channel]
        if topology:
            cmd.extend(["--topology", topology])
        if args.source:
            cmd.extend(["--source-branch", args.source])
        if apply_flag:
            cmd.extend(["--apply", "--strict-pending"])
        return run_cmd(cmd, root=root, env=env)

    if action == "build-remote":
        ref = args.ref or current_branch(root)
        return run_cmd(
            [sys.executable, "scripts/github/dispatch_workflow.py", "release", "--ref", ref, "--input", f"operation=build-{args.platform}"],
            root=root,
        )

    if action == "release-candidate":
        ref = args.ref or "stable"
        code = run_cmd(
            [sys.executable, "scripts/github/dispatch_workflow.py", "release", "--ref", ref, "--input", "operation=build-web"],
            root=root,
        )
        if code == 0:
            print(
                "The release gate does not run for dispatched builds; "
                "download the candidate with: gh run download <run-id> -n web-build"
            )
        return code

    if action == "android-apk":
        if args.local:
            flutter_proc = capture_cmd([sys.executable, "scripts/ci/local_ci.py", "--flutter-bin"], root=root, timeout=120)
            if flutter_proc.returncode != 0 or not flutter_proc.stdout.strip():
                print(flutter_proc.stderr.strip() or "Could not locate CI-pinned Flutter binary.", file=sys.stderr)
                return 1
            flutter_dir = str(Path(flutter_proc.stdout.strip()).parent)
            env = {**os.environ, "PATH": f"{flutter_dir}{os.pathsep}{os.environ.get('PATH', '')}"}
            code = run_cmd(["bash", "scripts/release/android_drive.sh", "build"], root=root, env=env)
            if code != 0:
                return code
            return run_cmd(["bash", "scripts/release/android_drive.sh", "upload"], root=root, env=env)
        ref = args.ref or "stable"
        return run_cmd(
            [
                sys.executable, "scripts/github/dispatch_workflow.py", "manual-tools",
                "--ref", ref, "--input", "tool=android-drive-test", "--input", f"ref={ref}",
            ],
            root=root,
        )

    if action == "docs-publish":
        ref = args.ref or "develop"
        return run_cmd(
            [sys.executable, "scripts/github/dispatch_workflow.py", "release", "--ref", ref, "--input", "operation=docs-publish"],
            root=root,
        )

    if action == "poll":
        state_dir = root / ".deployment-state" / "poll" / args.env
        state_dir.mkdir(parents=True, exist_ok=True)
        deploy_pkg = root / "packages/foodsavr_deploy"
        pub = capture_cmd(["dart", "pub", "get"], cwd=deploy_pkg, timeout=60)
        if pub.returncode != 0:
            print(pub.stderr.strip(), file=sys.stderr)
            return pub.returncode
        token_proc = capture_cmd(["gcloud", "auth", "print-access-token"], root=root)
        if token_proc.returncode != 0 or not token_proc.stdout.strip():
            print(token_proc.stderr.strip() or "gcloud auth print-access-token failed", file=sys.stderr)
            return 1
        env = {**os.environ, "ACCESS_TOKEN": token_proc.stdout.strip()}
        return run_cmd(
            ["dart", "run", "bin/levels.dart", "poll", "--env", args.env, "--state", str(state_dir / "state.json")],
            cwd=deploy_pkg,
            env=env,
        )

    if action == "monitor":
        url = args.url or os.environ.get("MONITOR_TARGET_URL", "")
        if not url:
            print("Usage: ./foodsavr deploy monitor --url <url> [--apply]  (or set MONITOR_TARGET_URL)", file=sys.stderr)
            return 2
        cmd = ["bash", "scripts/monitoring/monitor_web.sh", url]
        if _should_apply(args):
            cmd.append("--apply")
        return run_cmd(cmd, root=root)

    print(f"error: unknown deploy subcommand: {action}", file=sys.stderr)
    return 2


# ---------------------------------------------------------------------------
# 7. agents
# ---------------------------------------------------------------------------

AGENTCTL_SUBCOMMANDS = (
    "status", "usage", "harness-usage", "sessions", "skills", "router", "workflow",
    "telemetry", "stats", "doctor", "heal", "trace", "knowledge",
    "policy", "runs", "context", "query", "maintain", "check-push",
    "check-pr", "provenance",
)


def handle_agents(args: Any, root: Path) -> int:
    action = getattr(args, "agents_action", None)
    if action is None:
        print(
            "Usage: ./foodsavr agents <status|usage|sessions|skills|router|workflow|telemetry|stats|doctor|heal|audit|disable-orphaned-workflows|...> [args...]",
            file=sys.stderr,
        )
        return 2

    if action == "audit":
        ref = args.ref or "develop"
        return run_cmd(
            [sys.executable, "scripts/github/dispatch_workflow.py", "agent-ops", "--ref", ref, "--input", "operation=audit"],
            root=root,
        )

    if action == "disable-orphaned-workflows":
        cmd = ["scripts/agents/agentctl", "workflow", "disable-orphaned"]
        if _should_apply(args):
            cmd.append("--apply")
        return run_cmd(cmd, root=root)

    if action in AGENTCTL_SUBCOMMANDS:
        passthrough = list(getattr(args, "agent_args", []) or [])
        return run_cmd(["scripts/agents/agentctl", action, *passthrough], root=root)

    print(f"error: unknown agents subcommand: {action}", file=sys.stderr)
    return 2


# ---------------------------------------------------------------------------
# 8. doctor
# ---------------------------------------------------------------------------


def handle_doctor(args: Any, root: Path) -> int:
    action = getattr(args, "doctor_action", None)
    if action == "menu":
        cmd = [sys.executable, "scripts/human/humanctl.py"]
        if args.check:
            cmd.append("--check")
        elif args.interactive:
            pass
        else:
            cmd.append("--list")
        return run_cmd(cmd, root=root)

    # Unified health check: setupctl verify + agentctl status
    setup_cmd = [
        sys.executable, "scripts/setup/setupctl.py", "verify",
        "--profile", args.profile, "-o", "json",
    ]
    if args.offline:
        setup_cmd.append("--offline")
    if args.repo:
        setup_cmd.extend(["--repo", args.repo])

    agent_cmd = ["scripts/agents/agentctl", "status", "-o", "json"]
    if args.offline:
        agent_cmd.append("--offline")

    setup_proc = capture_cmd(setup_cmd, root=root, timeout=90)
    agent_proc = capture_cmd(agent_cmd, root=root, timeout=90)

    try:
        setup_data = json.loads(setup_proc.stdout) if setup_proc.stdout.strip() else {"ready": False, "error": setup_proc.stderr.strip()}
    except ValueError:
        setup_data = {"ready": False, "error": setup_proc.stderr.strip() or setup_proc.stdout.strip()}

    try:
        agent_data = json.loads(agent_proc.stdout) if agent_proc.stdout.strip() else {"error": agent_proc.stderr.strip()}
    except ValueError:
        agent_data = {"error": agent_proc.stderr.strip() or agent_proc.stdout.strip()}

    setup_checks = setup_data.get("checks", [])
    failing_setup = [c for c in setup_checks if not c.get("ok")]
    owner_actions = (agent_data.get("status") or {}).get("reconcile", {}).get("owner", [])
    agent_ok = agent_proc.returncode == 0 and not owner_actions
    overall_ok = bool(setup_data.get("ready")) and agent_ok

    if args.json:
        payload = {
            "ok": overall_ok,
            "profile": args.profile,
            "offline": bool(args.offline),
            "setup": setup_data,
            "agents": agent_data,
        }
        print(json.dumps(payload, indent=2, sort_keys=True))
        return 0 if overall_ok else 1

    print(f"FoodSavr doctor (profile: {args.profile}{' [offline]' if args.offline else ''})")
    print()
    print(f"Setup verification: {'OK' if setup_data.get('ready') else 'ATTENTION NEEDED'}")
    if failing_setup:
        for check in failing_setup:
            print(f"  - {check.get('name')}: {check.get('detail')}")
            if check.get("remediation"):
                print(f"    Fix: {check['remediation']}")
    elif setup_data.get("error"):
        print(f"  - error: {setup_data['error']}")
    else:
        print(f"  All {len(setup_checks)} setup checks passed.")

    print()
    print(f"Agent system: {'OK' if agent_ok else 'ATTENTION NEEDED'}")
    if owner_actions:
        for item in owner_actions:
            print(f"  - {item.get('component')}: {item.get('action')}")
    elif agent_data.get("error"):
        print(f"  - error: {agent_data['error']}")
    else:
        print("  No pending owner actions.")

    print()
    print("Manual processes & bypasses: ./foodsavr doctor menu")
    return 0 if overall_ok else 1


# ---------------------------------------------------------------------------
# 9. app (companion text-mode app CLI dispatcher)
# ---------------------------------------------------------------------------


def discover_app_cli(root: Path) -> list[str] | None:
    """Resolve the companion text-mode FoodSavr app CLI entrypoint if installed."""
    override = os.environ.get("FOODSAVR_APP_CLI", "").strip()
    if override:
        return shlex.split(override)

    manifest = root / APP_CLI_MANIFEST
    if manifest.is_file():
        try:
            data = json.loads(manifest.read_text(encoding="utf-8"))
            argv = data.get("argv")
            if isinstance(argv, list) and argv and all(isinstance(x, str) for x in argv):
                return argv
        except ValueError:
            pass

    for rel in APP_CLI_DART_CANDIDATES:
        candidate = root / rel
        if candidate.is_file():
            return ["dart", "run", rel]

    return None


def _ensure_dart_package_deps(entrypoint: list[str], root: Path) -> int:
    """Resolve Dart package dependencies lazily for `dart run packages/<pkg>/bin/...`."""
    if len(entrypoint) >= 3 and entrypoint[0] == "dart" and entrypoint[1] == "run":
        resolved_root = root.resolve()
        target = (resolved_root / entrypoint[2]).resolve()
        for parent in target.parents:
            if parent == resolved_root:
                break
            if (parent / "pubspec.yaml").is_file():
                pkg_config = parent / ".dart_tool" / "package_config.json"
                if not pkg_config.is_file():
                    proc = subprocess.run(
                        ["dart", "pub", "--directory", str(parent), "get"],
                        cwd=resolved_root,
                        stdout=sys.stderr,
                        stderr=sys.stderr,
                        check=False,
                    )
                    return proc.returncode
                break
    return 0


def handle_app(args: Any, root: Path) -> int:
    app_args = list(getattr(args, "app_args", []) or [])
    if app_args and app_args[0] == "--":
        app_args = app_args[1:]
    entrypoint = discover_app_cli(root)
    if entrypoint is None:
        print(
            "foodsavr app: no text-mode app CLI entrypoint is installed in this checkout.\n"
            f"Checked FOODSAVR_APP_CLI, {APP_CLI_MANIFEST}, and {', '.join(APP_CLI_DART_CANDIDATES)}.\n"
            "Set FOODSAVR_APP_CLI or register an entrypoint in .agents/cli/app.json to enable `foodsavr app`.",
            file=sys.stderr,
        )
        return 2
    boot_rc = _ensure_dart_package_deps(entrypoint, root)
    if boot_rc != 0:
        return boot_rc
    return run_cmd([*entrypoint, *app_args], root=root)
