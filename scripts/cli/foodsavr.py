#!/usr/bin/env python3
"""Unified FoodSavr developer CLI.

Replaces the fragmented Makefile + multi-script surface with 10 cohesive dev
command groups (`setup`, `run`, `check`, `work`, `pr`, `deploy`, `agents`,
`doctor`, `todo`, `e2e`) plus a reserved `app` dispatcher for the companion
text-mode app CLI.

Behavior:
  - `./foodsavr` on an interactive TTY launches the guided interactive menu.
  - `./foodsavr` off-TTY prints a concise agent-safe overview and exits 2.
  - `./foodsavr --help` prints the overview and exits 0.
  - Unknown commands or flags always exit 2 with close-match suggestions.
  - Mutating commands default to dry-run / plan mode unless `--apply` (or
    `--yes`) is passed; `--dry-run` always overrides to read-only.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path
from typing import NoReturn

CLI_DIR = Path(__file__).resolve().parent
if str(CLI_DIR) not in sys.path:
    sys.path.insert(0, str(CLI_DIR))

from common import is_interactive_tty, resolve_root, suggest_close  # noqa: E402
from e2e import handle_e2e  # noqa: E402
from emulators import SERVE_WEB_PORT  # noqa: E402
from handlers import (  # noqa: E402
    AGENTCTL_SUBCOMMANDS,
    handle_agents,
    handle_app,
    handle_check,
    handle_deploy,
    handle_doctor,
    handle_pr,
    handle_run,
    handle_setup,
    handle_work,
)
from interactive import run_interactive  # noqa: E402
from todo import TODO_HELP_EPILOG, handle_todo  # noqa: E402

TOP_LEVEL_COMMANDS: tuple[tuple[str, str], ...] = (
    ("setup", "Onboard, probe, plan, verify, scaffold, hooks, secrets, infra, knowledge"),
    ("run", "Run app (dev/chrome/web/widgetbook), build, deps, emulators, seed, version bump"),
    ("check", "Local CI checks, analyze, format, fix, tests, rules, locales, docs, clean"),
    ("work", "Worktrees, git bisect, preflight, push, PR sync and review comments"),
    ("pr", "Manual merge, merge gate, validation, review dispatch, governance switches"),
    ("deploy", "Web hosting, Firestore rules, Remote Config, promote, release, monitor, poll"),
    ("agents", "Agent status, usage, sessions, skills, router, workflow, telemetry, stats"),
    ("doctor", "Unified setup + agent health check and human-only bypass menu"),
    ("todo", "Ranked list of what to work on next (PRs, issues, backlog in repo-decided order)"),
    ("e2e", "Fast E2E testing: app runtime (emulators + web server) and browser/Playwright runner"),
)

# Pipeline bypass commands that must remain covered by scripts/human/menu.toml
# (replaces the old make/bypass.mk .PHONY inventory).
BYPASS_COMMANDS: tuple[str, ...] = (
    "pr merge",
    "pr gate",
    "pr validate",
    "pr dispatch",
    "pr review",
    "pr auto-merge",
    "pr agent-review",
    "pr risk-bypass",
    "deploy build-remote",
    "deploy promote",
    "deploy web",
    "deploy release-candidate",
    "deploy android-apk",
    "deploy docs-publish",
    "deploy poll",
    "deploy monitor",
    "check docs",
    "agents audit",
)


class FoodSavrArgumentParser(argparse.ArgumentParser):
    """ArgumentParser with close-match suggestions and strict exit code 2."""

    def error(self, message: str) -> NoReturn:
        self.print_usage(sys.stderr)
        hint = self._suggestion_hint(message)
        self.exit(2, f"{self.prog}: error: {message}{hint}\n")

    def _suggestion_hint(self, message: str) -> str:
        if "invalid choice:" not in message:
            return ""
        # Extract the unknown token inside quotes: invalid choice: 'foo' (choose from ...)
        parts = message.split("'", 2)
        if len(parts) < 3:
            return ""
        token = parts[1]
        choices = self._subcommand_choices()
        matches = suggest_close(token, choices)
        if matches:
            return f"\nDid you mean: {', '.join(matches)}?"
        return ""

    def _subcommand_choices(self) -> list[str]:
        choices: list[str] = []
        for action in self._actions:
            if isinstance(action, argparse._SubParsersAction) and action.choices:
                choices.extend(action.choices.keys())
        return choices


def render_overview() -> str:
    lines = [
        "Usage: ./foodsavr [command] [subcommand] [options]",
        "",
        "FoodSavr unified developer CLI.",
        "Run `./foodsavr` with no arguments in a terminal for the interactive menu.",
        "",
        "Developer commands:",
    ]
    for name, desc in TOP_LEVEL_COMMANDS:
        lines.append(f"  {name:<10} {desc}")
    lines.extend([
        "",
        "App runtime:",
        "  app        Dispatch to the companion text-mode FoodSavr app CLI",
        "",
        "Global conventions:",
        "  Mutating commands default to dry-run / plan mode unless `--apply` (or `--yes`) is passed.",
        "  `--dry-run` always forces a read-only preview. Run `./foodsavr <command> --help` for details.",
    ])
    return "\n".join(lines) + "\n"


def _add_safety_flags(parser: argparse.ArgumentParser, *, include_yes: bool = False) -> None:
    parser.add_argument("--apply", action="store_true", help="execute the mutation (default is dry-run / plan)")
    parser.add_argument("--dry-run", action="store_true", help="preview without mutating (overrides --apply)")
    if include_yes:
        parser.add_argument("-y", "--yes", action="store_true", help="confirm without prompting")


def build_parser() -> FoodSavrArgumentParser:
    parser = FoodSavrArgumentParser(
        prog="./foodsavr",
        description="Unified FoodSavr developer CLI.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        add_help=False,
    )
    parser.add_argument("-h", "--help", action="store_true", help="show overview and exit")
    top = parser.add_subparsers(dest="command", metavar="<command>")

    # ------------------------------------------------------------------
    # 1. setup
    # ------------------------------------------------------------------
    p_setup = top.add_parser("setup", help="Onboard, probe, plan, verify, scaffold, hooks, secrets, infra, knowledge")
    p_setup.add_argument("--list", action="store_true", help="list remaining setup steps (wizard)")
    p_setup.add_argument("--profile", choices=("local-dev", "fork-agents", "full-cloud"), default=None)
    p_setup.add_argument("--repo", default=None, help="GitHub repository (OWNER/NAME)")
    p_setup.set_defaults(handler=handle_setup)
    setup_sub = p_setup.add_subparsers(dest="setup_action", metavar="<action>")

    s_wiz = setup_sub.add_parser("wizard", help="Run guided interactive setup wizard")
    s_wiz.add_argument("--profile", choices=("local-dev", "fork-agents", "full-cloud"), default=None)
    s_wiz.add_argument("--repo", default=None)
    s_wiz.add_argument("--list", action="store_true", help="list remaining setup steps without mutating")

    s_probe = setup_sub.add_parser("probe", help="Inspect local tools, git remotes, and GitHub state")
    s_probe.add_argument("--repo", default=None)
    s_probe.add_argument("--offline", action="store_true")
    s_probe.add_argument("--json", action="store_true")

    s_plan = setup_sub.add_parser("plan", help="Compute agent/human setup plan")
    s_plan.add_argument("--profile", choices=("local-dev", "fork-agents", "full-cloud"), default="local-dev")
    s_plan.add_argument("--topology", choices=("single", "two-stage", "full-channels"), default="full-channels")
    s_plan.add_argument("--firebase-plan", choices=("spark", "blaze"), default="spark")
    s_plan.add_argument("--repo", default=None)
    s_plan.add_argument("--write-dir", default=None)
    s_plan.add_argument("--offline", action="store_true")
    s_plan.add_argument("--json", action="store_true")

    s_verify = setup_sub.add_parser("verify", help="Verify setup and live platform health (health.toml)")
    s_verify.add_argument("--profile", choices=("local-dev", "fork-agents", "full-cloud"), default="local-dev")
    s_verify.add_argument("--topology", choices=("single", "two-stage", "full-channels"), default=None)
    s_verify.add_argument("--repo", default=None)
    s_verify.add_argument("--offline", action="store_true")
    s_verify.add_argument("--json", action="store_true")

    s_scaf = setup_sub.add_parser("scaffold", help="Idempotently scaffold local-dev files and git hooks")
    s_scaf.add_argument("--profile", choices=("local-dev", "fork-agents", "full-cloud"), default="local-dev")
    s_scaf.add_argument("--topology", choices=("single", "two-stage", "full-channels"), default="full-channels")
    s_scaf.add_argument("--repo", default=None)
    s_scaf.add_argument("--force", action="store_true")
    s_scaf.add_argument("--json", action="store_true")

    setup_sub.add_parser("hooks", help="Install repository Git hooks (.githooks)")

    s_fork = setup_sub.add_parser("fork", help="Fork upstream repository safely")
    s_fork.add_argument("--upstream", default=None)
    s_fork.add_argument("--json", action="store_true")
    _add_safety_flags(s_fork, include_yes=True)

    s_br = setup_sub.add_parser("branches", help="Create missing release channel branches")
    s_br.add_argument("--repo", default=None)
    s_br.add_argument("--topology", choices=("single", "two-stage", "full-channels"), default=None)
    s_br.add_argument("--json", action="store_true")
    _add_safety_flags(s_br, include_yes=True)

    s_ep = setup_sub.add_parser("event-policy", help="Allow pull_request_target for trusted workflows (owner)")
    s_ep.add_argument("--repo", default=None)
    s_ep.add_argument("--json", action="store_true")
    _add_safety_flags(s_ep, include_yes=True)

    s_ea = setup_sub.add_parser("enable-actions", help="Enable GitHub Actions on a fork")
    s_ea.add_argument("--repo", default=None)
    s_ea.add_argument("--json", action="store_true")
    _add_safety_flags(s_ea, include_yes=True)

    s_sec = setup_sub.add_parser("secrets", help="List or rotate registry secrets (dry-run unless --apply/--yes)")
    s_sec.add_argument("names", nargs="*", help="secret names (or @group) to rotate; omit to list")
    s_sec.add_argument("--group", action="append", default=[], help="rotate a whole secret group after a leak")
    s_sec.add_argument("--low-effort", action="store_true", help="rotate every low-effort registry entry")
    s_sec.add_argument("--sink", action="append", choices=("env", "github", "github-variable"), default=[])
    s_sec.add_argument("--only-sink", action="append", choices=("env", "github", "github-variable"), default=[])
    s_sec.add_argument("--repo", default=None)
    s_sec.add_argument("--list", action="store_true", help="list registry entries")
    _add_safety_flags(s_sec, include_yes=True)

    s_infra = setup_sub.add_parser("infra", help="Plan or apply Terraform infrastructure (github|gcp)")
    s_infra.add_argument("target", choices=("github", "gcp"), help="infrastructure stack")
    s_infra.add_argument("--env", default=None, help="environment in deploy/instance.yaml (gcp)")
    s_infra.add_argument("--repo", default=None, help="GitHub repository (OWNER/NAME)")
    s_infra.add_argument("--app-check", choices=("ENFORCED", "UNENFORCED"), default=None)
    _add_safety_flags(s_infra)

    s_sa = setup_sub.add_parser("social-auth", help="Configure or check social sign-in")
    s_sa.add_argument("--check", action="store_true")

    s_rt = setup_sub.add_parser("router", help="Configure, check, or display the agent router matrix")
    s_rt.add_argument("--check", action="store_true")
    s_rt.add_argument("--matrix", action="store_true")

    setup_sub.add_parser("monitoring", help="Check or configure web monitoring")

    s_kn = setup_sub.add_parser("knowledge", help="Install, verify, or refresh knowledge indexes (Repowise + agentctl)")
    s_kn.add_argument("knowledge_action", nargs="?", choices=("refresh", "setup", "check"), default="refresh")

    # ------------------------------------------------------------------
    # 2. run
    # ------------------------------------------------------------------
    p_run = top.add_parser("run", help="Run app, golden-path web stack, build artifacts, emulators, seed, and version bump")
    p_run.set_defaults(handler=handle_run)
    run_sub = p_run.add_subparsers(dest="run_action", metavar="<action>")

    r_dev = run_sub.add_parser("dev", help="Run the Flutter app (development flavor with emulators by default)")
    r_dev.add_argument("--prod", action="store_true", help="use production flavor (skips emulators)")
    r_dev.add_argument("--device", "-d", default=None, help="Flutter device ID")
    r_dev.add_argument("--no-emulators", action="store_true", help="do not start local Firebase emulators")

    r_chrome = run_sub.add_parser("chrome", help="Run the web app in Chrome (with local emulators by default)")
    r_chrome.add_argument("--prod", action="store_true", help="use production flavor instead of emulators")

    r_web = run_sub.add_parser("web", help="Golden path: emulators + release web build + serve (for local verification and E2E)")
    r_web.add_argument("--base-href", default="/", help="base href for web build (default: /)")
    r_web.add_argument("--port", type=int, default=8738, help="HTTP port to serve build/web on (default: 8738)")

    run_sub.add_parser("widgetbook", help="Run the Widgetbook catalog in Chrome")
    run_sub.add_parser("deps", help="Check CI Flutter pin, fetch packages, and generate missing code")

    r_inst = run_sub.add_parser("install", help="Install built app onto a connected device")
    r_inst.add_argument("--prod", action="store_true", help="install production flavor")

    r_build = run_sub.add_parser("build", help="Build generated code, web bundle, or Android APK")
    r_build.add_argument("build_target", choices=("code", "web", "apk"))
    r_build.add_argument("--watch", action="store_true", help="watch mode (code target)")
    r_build.add_argument("--release", action="store_true", help="release production APK (apk target)")
    r_build.add_argument("--debug", action="store_true", help="debug development APK (default for apk)")
    r_build.add_argument("--base-href", default="/", help="base href for web build (default: /)")
    r_build.add_argument("--serve", action="store_true", help="serve build/web locally after building")
    r_build.add_argument("--port", type=int, default=SERVE_WEB_PORT, help=f"HTTP port for --serve (default: {SERVE_WEB_PORT})")

    r_emu = run_sub.add_parser("emulators", help="Start, stop, or open UI for local Firebase emulators")
    r_emu.add_argument("emulators_action", choices=("start", "stop", "ui"))

    r_seed = run_sub.add_parser("seed", help="Seed local emulator (or remote database with --remote-config --apply)")
    r_seed.add_argument("--remote-config", default=None, help="remote seed credentials file (dry-run unless --apply)")
    _add_safety_flags(r_seed)

    r_bump = run_sub.add_parser("version-bump", help="Bump pubspec.yaml version (dry-run unless --apply)")
    r_bump.add_argument("part", choices=("major", "minor", "patch"), help="semantic version component")
    r_bump.add_argument("--file", default=None, help="target pubspec path (default: pubspec.yaml)")
    _add_safety_flags(r_bump)

    # ------------------------------------------------------------------
    # 3. check
    # ------------------------------------------------------------------
    p_check = top.add_parser("check", help="Run local checks, CI groups, tests, locales, and docs build")
    p_check.add_argument("--no-cache", action="store_true", help="ignore .check.sha256 cache")
    p_check.set_defaults(handler=handle_check)
    check_sub = p_check.add_subparsers(dest="check_action", metavar="<action>")

    c_ci = check_sub.add_parser("ci", help="Run local CI checks for changed areas (scripts/ci/local_ci.py)")
    c_ci.add_argument("--group", action="append", choices=("agents", "dart", "docs", "infra", "release", "workflows"))
    c_ci.add_argument("--all", action="store_true")
    c_ci.add_argument("--staged", action="store_true")
    c_ci.add_argument("--base", default=None)
    c_ci.add_argument("--list", action="store_true")
    c_ci.add_argument("--no-cache", action="store_true")
    c_ci.add_argument("--pre-push", action="store_true")

    check_sub.add_parser("analyze", help="Run Flutter static analysis")
    c_fmt = check_sub.add_parser("format", help="Format Dart code (or verify with --check)")
    c_fmt.add_argument("--check", action="store_true", help="check formatting without writing")
    check_sub.add_parser("fix", help="Apply automated Dart fixes")

    c_test = check_sub.add_parser("test", help="Run CI-selected Dart tests")
    c_test.add_argument("--all", action="store_true", help="run the full Dart test suite")
    c_test.add_argument("--relevant", action="store_true", help="run scripts/ci/relevant_tests.py --run")

    check_sub.add_parser("rules", help="Run Firestore security rules unit tests against emulators")

    c_loc = check_sub.add_parser("locales", help="Check, list, clean, or generate localization keys")
    c_loc.add_argument("locales_action", nargs="?", choices=("check", "list", "clean", "generate"), default="check")

    check_sub.add_parser("shape-sync", help="Check shaped artifacts and registry anchors (ADR 0004)")
    check_sub.add_parser("di-roots", help="Check DI composition roots")
    check_sub.add_parser("domain-imports", help="Enforce domain and layer boundaries (ADR 0013)")
    check_sub.add_parser("web-js", help="Check hand-written JavaScript under web/**")
    check_sub.add_parser("docs", help="Build and verify the documentation site locally")
    check_sub.add_parser("clean", help="Remove Flutter build artifacts and check caches")

    # ------------------------------------------------------------------
    # 4. work
    # ------------------------------------------------------------------
    p_work = top.add_parser("work", help="Worktrees, git bisect, preflight, push, and PR comment helpers")
    p_work.set_defaults(handler=handle_work)
    work_sub = p_work.add_subparsers(dest="work_action", metavar="<action>")

    w_wt = work_sub.add_parser("worktree", help="Create a git worktree starting at origin/develop")
    w_wt.add_argument("name", help="issue number or branch name")
    w_wt.add_argument("--dir", default="", help="optional worktree directory override")
    w_wt.add_argument("--task", default="", help="optional task note")

    w_bi = work_sub.add_parser("bisect", help="Worktree-isolated git bisect (forwards args to git_bisect.py)")
    w_bi.add_argument("bisect_args", nargs=argparse.REMAINDER, help="arguments forwarded to scripts/git_bisect.py")

    work_sub.add_parser("preflight", help="Verify working tree is clean and up to date with upstream")

    w_push = work_sub.add_parser("push", help="Run checks, verify Agent-Session trailer, and push current branch")
    w_push.add_argument("--dry-run", action="store_true", help="run all checks but print the git push command instead")

    w_sync = work_sub.add_parser("sync-pr", help="Rebase PR branch with its base branch on GitHub")
    w_sync.add_argument("--pr", type=int, default=None, help="PR number (default: current branch PR)")

    w_lm = work_sub.add_parser("linkmap", help="Manage the data-source semantic link map (tool/linkmap/linkmap.json)")
    lm_sub = w_lm.add_subparsers(dest="linkmap_action", metavar="<action>", required=True)
    lm_list = lm_sub.add_parser("list", help="List all sources and links")
    lm_list.add_argument("--map", default=None, help="map file override (default tool/linkmap/linkmap.json)")
    lm_show = lm_sub.add_parser("show", help="Show one source or link as JSON")
    lm_show.add_argument("id")
    lm_show.add_argument("--map", default=None)
    lm_links = lm_sub.add_parser("links", help="List links, optionally filtered by source")
    lm_links.add_argument("source", nargs="?", default=None)
    lm_links.add_argument("--map", default=None)
    lm_val = lm_sub.add_parser("validate", help="Check referential integrity of links")
    lm_val.add_argument("--map", default=None)
    lm_add_s = lm_sub.add_parser("add-source", help="Add a source (dry-run unless --apply)")
    lm_add_s.add_argument("id")
    lm_add_s.add_argument("kind", help="http_api|dump|database|backend|fixture|local_pipeline|local_feature")
    lm_add_s.add_argument("fields", nargs="*", help="extra key=value fields")
    lm_add_l = lm_sub.add_parser("add-link", help="Add a semantic link (dry-run unless --apply)")
    lm_add_l.add_argument("id")
    lm_add_l.add_argument("src", help="from source id")
    lm_add_l.add_argument("dst", help="to source id")
    lm_add_l.add_argument("via", help="join key")
    lm_add_l.add_argument("fields", nargs="*", help="extra key=value fields (e.g. semantics=...)")
    lm_rm = lm_sub.add_parser("remove", help="Remove a source or link (dry-run unless --apply)")
    lm_rm.add_argument("id")
    for p in (lm_add_s, lm_add_l, lm_rm):
        p.add_argument("--map", default=None, help="map file override (default tool/linkmap/linkmap.json)")
        p.add_argument("--apply", action="store_true", help="write the change (default is dry-run)")
        p.add_argument("--dry-run", action="store_true", help="preview only (overrides --apply)")
        p.add_argument("-y", "--yes", action="store_true", help="confirm without prompting")

    w_com = work_sub.add_parser("comments", help="Inspect or resolve PR review threads")
    com_sub = w_com.add_subparsers(dest="comments_action", metavar="<action>", required=True)
    com_act = com_sub.add_parser("active", help="Show the next unresolved PR review comment")
    com_act.add_argument("--refresh", action="store_true", help="bypass local comment cache")
    com_sub.add_parser("resolve-active", help="Resolve active PR review threads")
    com_sub.add_parser("resolve-outdated", help="Resolve outdated PR review threads")
    com_thr = com_sub.add_parser("resolve-thread", help="Resolve specific PR review thread IDs")
    com_thr.add_argument("--id", action="append", required=True, help="GraphQL thread node ID (repeatable)")

    # ------------------------------------------------------------------
    # 5. pr
    # ------------------------------------------------------------------
    p_pr = top.add_parser("pr", help="Manual merge, merge gate, validation, review, and governance switches")
    p_pr.set_defaults(handler=handle_pr)
    pr_sub = p_pr.add_subparsers(dest="pr_action", metavar="<action>")

    pr_m = pr_sub.add_parser("merge", help="Rebase-merge one PR after safeguards pass (dry-run unless --apply)")
    pr_m.add_argument("--pr", type=int, required=True, help="PR number")
    pr_m.add_argument("--repo", default=None)
    pr_m.add_argument("--override-review", action="store_true", help="explicitly override review safeguards")
    pr_m.add_argument("--reason", default=None, help="audit reason required with --override-review")
    _add_safety_flags(pr_m)

    pr_g = pr_sub.add_parser("gate", help="Run one merge-gate reconcile pass (dry-run unless --apply)")
    pr_g.add_argument("--repo", default=None)
    pr_g.add_argument("--max-merges", type=int, default=None)
    _add_safety_flags(pr_g)

    pr_v = pr_sub.add_parser("validate", help="Dispatch full Validation workflow on a branch")
    pr_v.add_argument("--ref", default=None, help="git ref (default: current branch)")

    pr_r = pr_sub.add_parser("review", help="Re-run adaptive agent review on a PR")
    pr_r.add_argument("--pr", type=int, required=True, help="PR number")
    pr_r.add_argument("--ref", default="develop", help="workflow ref (default: develop)")

    pr_d = pr_sub.add_parser("dispatch", help="Dispatch any workflow with workflow_dispatch")
    pr_d.add_argument("workflow", help="workflow file name (with or without .yml)")
    pr_d.add_argument("--ref", required=True, help="ref to run on")
    pr_d.add_argument("--input", "-f", action="append", default=[], metavar="KEY=VALUE")

    pr_am = pr_sub.add_parser("auto-merge", help="Toggle repository variable AUTO_MERGE (on|off)")
    pr_am.add_argument("mode", choices=("on", "off"))
    pr_am.add_argument("--repo", default=None)
    pr_am.add_argument("--dry-run", action="store_true")

    pr_ar = pr_sub.add_parser("agent-review", help="Toggle repository variable AGENT_REVIEW (on|off)")
    pr_ar.add_argument("mode", choices=("on", "off"))
    pr_ar.add_argument("--repo", default=None)
    pr_ar.add_argument("--dry-run", action="store_true")

    pr_rb = pr_sub.add_parser("risk-bypass", help="Toggle ADR 0012 RISK_BYPASS (on|off)")
    pr_rb.add_argument("mode", choices=("on", "off"))
    pr_rb.add_argument("--severity", choices=("low", "medium", "high", "all"), default=None)
    pr_rb.add_argument("--until", default=None, help="expiry date YYYY-MM-DD (required for on)")
    pr_rb.add_argument("--repo", default=None)
    pr_rb.add_argument("--dry-run", action="store_true")

    # ------------------------------------------------------------------
    # 6. deploy
    # ------------------------------------------------------------------
    p_dep = top.add_parser("deploy", help="Web deploy, rules, Remote Config, promotion, release, and monitoring")
    p_dep.set_defaults(handler=handle_deploy)
    dep_sub = p_dep.add_subparsers(dest="deploy_action", metavar="<action>")

    d_web = dep_sub.add_parser("web", help="Build and deploy web app locally to Firebase Hosting (plan unless --apply/--yes)")
    d_web.add_argument("--env", required=True, help="environment in deploy/instance.yaml")
    d_web.add_argument("--channel", default=None, help="release channel Hosting site")
    d_web.add_argument("--target", choices=("live", "preview"), default="live")
    d_web.add_argument("--expires", default=None, help="preview lifetime, e.g. 4h")
    d_web.add_argument("--branch", default=None)
    d_web.add_argument("--web-env-file", default=None)
    _add_safety_flags(d_web, include_yes=True)

    d_rules = dep_sub.add_parser("rules", help="Deploy tracked firestore.rules (dry-run unless --apply)")
    d_rules.add_argument("--env", required=True, help="environment in deploy/instance.yaml")
    _add_safety_flags(d_rules)

    d_rc = dep_sub.add_parser("remote-config", help="Generate or publish feature-module Remote Config templates")
    rc_sub = d_rc.add_subparsers(dest="rc_action", metavar="<action>", required=True)
    rc_sub.add_parser("generate", help="Regenerate deploy/remote-config/{test,production}.json")
    rc_pub = rc_sub.add_parser("publish", help="Publish missing module_* keys (plan unless --apply)")
    rc_pub.add_argument("--env", choices=("test", "production"), required=True)
    rc_pub.add_argument("--project", default=None)
    _add_safety_flags(rc_pub)

    d_prom = dep_sub.add_parser("promote", help="Fast-forward a release channel (dry-run unless --apply)")
    d_prom.add_argument("--channel", choices=("daily", "weekly", "stable"), required=True)
    d_prom.add_argument("--source", default=None, help="source branch override")
    d_prom.add_argument("--dispatch", action="store_true", help="dispatch release.yml promote on Actions instead of locally")
    d_prom.add_argument("--ref", default=None, help="workflow ref for --dispatch (default: develop)")
    d_prom.add_argument("--repo", default=None)
    _add_safety_flags(d_prom)

    d_br = dep_sub.add_parser("build-remote", help="Dispatch release artifact build on GitHub Actions")
    d_br.add_argument("--platform", choices=("web", "android"), required=True)
    d_br.add_argument("--ref", default=None, help="git ref (default: current branch)")

    d_rcand = dep_sub.add_parser("release-candidate", help="Dispatch web release candidate build")
    d_rcand.add_argument("--ref", default="stable")

    d_apk = dep_sub.add_parser("android-apk", help="Deliver Android test APK to Google Drive")
    d_apk.add_argument("--ref", default="stable")
    d_apk.add_argument("--local", action="store_true", help="build and upload locally with CI-pinned Flutter")

    d_docs = dep_sub.add_parser("docs-publish", help="Dispatch documentation publish to GitHub Pages from develop (ADR 0016)")
    d_docs.add_argument("--ref", default="develop")

    d_poll = dep_sub.add_parser("poll", help="Poll environment usage against level limits")
    d_poll.add_argument("--env", required=True, help="environment in deploy/instance.yaml")

    d_mon = dep_sub.add_parser("monitor", help="Probe live site and run fault intake (dry-run unless --apply)")
    d_mon.add_argument("--url", default=None, help="target URL (default: MONITOR_TARGET_URL)")
    _add_safety_flags(d_mon)

    # ------------------------------------------------------------------
    # 7. agents
    # ------------------------------------------------------------------
    p_ag = top.add_parser("agents", help="Agent health, usage, sessions, skills, router, workflows, telemetry")
    p_ag.set_defaults(handler=handle_agents)
    ag_sub = p_ag.add_subparsers(dest="agents_action", metavar="<action>")

    ag_aud = ag_sub.add_parser("audit", help="Dispatch nightly agent-system audit workflow")
    ag_aud.add_argument("--ref", default="develop")

    ag_orph = ag_sub.add_parser("disable-orphaned-workflows", help="Disable orphaned workflows (dry-run unless --apply)")
    _add_safety_flags(ag_orph)

    for sub_name in AGENTCTL_SUBCOMMANDS:
        sub_p = ag_sub.add_parser(sub_name, help=f"Forward to `agentctl {sub_name}`", add_help=False)
        sub_p.add_argument("agent_args", nargs=argparse.REMAINDER)

    # ------------------------------------------------------------------
    # 8. doctor
    # ------------------------------------------------------------------
    p_doc = top.add_parser("doctor", help="Unified setup + agent health check and human-only bypass menu")
    p_doc.add_argument("--profile", choices=("local-dev", "fork-agents", "full-cloud"), default="local-dev")
    p_doc.add_argument("--repo", default=None)
    p_doc.add_argument("--offline", action="store_true")
    p_doc.add_argument("--json", action="store_true")
    p_doc.set_defaults(handler=handle_doctor)
    doc_sub = p_doc.add_subparsers(dest="doctor_action", metavar="<action>")

    doc_menu = doc_sub.add_parser("menu", help="List, validate, or open the human-only manual processes menu")
    doc_menu.add_argument("--check", action="store_true", help="verify every menu entry resolves")
    doc_menu.add_argument("--interactive", action="store_true", help="launch the interactive bypass menu (TTY only)")

    # ------------------------------------------------------------------
    # 9. todo
    # ------------------------------------------------------------------
    p_todo = top.add_parser(
        "todo",
        help="Ranked list of what to work on next (PRs, issues, backlog)",
        description=(
            "Print the ranked work queue: open PRs, then open issues, then backlog, "
            "in the repo-decided hierarchy order."
        ),
        epilog=TODO_HELP_EPILOG,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    p_todo.add_argument(
        "--hierarchy", default=None, metavar="CSV",
        help="bucket order, e.g. prs,issues,backlog (overrides TODO_HIERARCHY and the repo variable)",
    )
    p_todo.add_argument(
        "--format", choices=("table", "json", "markdown"), default="table",
        help="output format (default: table)",
    )
    p_todo.add_argument(
        "--offline", action="store_true",
        help="skip gh; use the local cache (.agents/state/todo-cache.json) or a local-only git view",
    )
    p_todo.set_defaults(handler=handle_todo)

    # ------------------------------------------------------------------
    # 10. e2e (fast E2E testing entry points, issue #696)
    # ------------------------------------------------------------------
    p_e2e = top.add_parser("e2e", help="Fast E2E testing: app runtime and browser/Playwright runner")
    p_e2e.set_defaults(handler=handle_e2e)
    e2e_sub = p_e2e.add_subparsers(dest="e2e_action", metavar="<action>")

    e2e_app = e2e_sub.add_parser("app", help="Plain-syntax app CLI: start/stop/status/seed the E2E app environment")
    app_sub = e2e_app.add_subparsers(dest="app_action", metavar="<command>")

    a_start = app_sub.add_parser(
        "start",
        help="Start emulators on the dedicated ports, build web, and serve it for E2E",
    )
    a_start.add_argument("--port", type=int, default=None, help=f"web server port (default: {SERVE_WEB_PORT})")
    a_start.add_argument("--rebuild", action="store_true", help="force a clean web rebuild")

    app_sub.add_parser("stop", help="Stop the E2E web server and Firebase emulators")

    a_status = app_sub.add_parser("status", help="Show E2E environment status (exit 0 when fully up)")
    a_status.add_argument("--json", action="store_true", help="print machine-readable status")

    app_sub.add_parser("seed", help="Seed the local emulators with demo data")

    e2e_browser = e2e_sub.add_parser("browser", help="Browser runtime CLI: open/status the app, run Playwright specs")
    br_sub = e2e_browser.add_subparsers(dest="browser_action", metavar="<command>")

    b_open = br_sub.add_parser("open", help="Open the served app in the default browser")
    b_open.add_argument("--url", default=None, help=f"URL to open (default: http://localhost:{SERVE_WEB_PORT})")

    br_sub.add_parser("status", help="Show the browser runtime endpoints (BASE_URL, emulator hosts)")

    b_pw = br_sub.add_parser(
        "playwright",
        help="Run Playwright specs under test/e2e/ against the locally served app (any or all specs)",
    )
    b_pw.add_argument("specs", nargs="*", help="spec files, e.g. tests/auth.spec.ts or auth.spec.ts (default: all specs)")
    b_pw.add_argument(
        "--project", action="append", choices=("smoke", "chromium", "mobile-chrome"), default=None,
        help="Playwright project to run (repeatable; default: smoke + chromium + mobile-chrome)",
    )
    b_pw.add_argument("--base-url", default=None, help=f"app URL for Playwright BASE_URL (default: http://localhost:{SERVE_WEB_PORT})")
    b_pw.add_argument("--install", action="store_true", help="run npm ci and playwright install chromium first")
    b_pw.add_argument("--no-teardown", action="store_true", help="keep emulators and web server running afterwards")

    # ------------------------------------------------------------------
    # 11. app (companion text-mode app CLI bridge)
    # ------------------------------------------------------------------
    p_app = top.add_parser("app", help="Dispatch to the companion text-mode FoodSavr app CLI", add_help=False)
    p_app.add_argument("app_args", nargs=argparse.REMAINDER)
    p_app.set_defaults(handler=handle_app)

    return parser


def registered_command_paths() -> set[str]:
    """Return every registered `<command>` and `<command> <subcommand>` path for validation."""
    parser = build_parser()
    paths: set[str] = set()

    def walk(p: argparse.ArgumentParser, prefix: tuple[str, ...]) -> None:
        if prefix:
            paths.add(" ".join(prefix))
        for action in p._actions:
            if isinstance(action, argparse._SubParsersAction) and action.choices:
                for name, subparser in action.choices.items():
                    walk(subparser, (*prefix, name))

    walk(parser, ())
    return paths


def main(argv: list[str] | None = None) -> int:
    raw = list(sys.argv[1:] if argv is None else argv)
    root = resolve_root()

    if not raw:
        if is_interactive_tty():
            return run_interactive(root)
        sys.stdout.write(render_overview())
        return 2

    if raw[0] in {"-h", "--help", "help"} and len(raw) == 1:
        sys.stdout.write(render_overview())
        return 0

    # Raw passthrough commands forward all remaining flags (including --help) verbatim.
    if raw[0] == "app":
        return int(handle_app(argparse.Namespace(app_args=raw[1:]), root))
    if len(raw) >= 2 and raw[0] == "agents" and raw[1] in AGENTCTL_SUBCOMMANDS:
        return int(handle_agents(argparse.Namespace(agents_action=raw[1], agent_args=raw[2:]), root))
    if len(raw) >= 2 and raw[0] == "work" and raw[1] == "bisect":
        return int(handle_work(argparse.Namespace(work_action="bisect", bisect_args=raw[2:]), root))

    parser = build_parser()
    args = parser.parse_args(raw)
    if args.help and not args.command:
        sys.stdout.write(render_overview())
        return 0

    handler = getattr(args, "handler", None)
    if handler is None:
        sys.stdout.write(render_overview())
        return 2
    return int(handler(args, root))


if __name__ == "__main__":
    raise SystemExit(main())
