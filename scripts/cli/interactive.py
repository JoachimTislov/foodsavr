"""Interactive TTY flow for bare `./foodsavr` invocation."""

from __future__ import annotations

import shlex
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

from common import current_branch, is_interactive_tty


@dataclass(frozen=True)
class PromptField:
    flag: str
    prompt: str
    required: bool = False
    default: str = ""
    choices: tuple[str, ...] = ()
    positional: bool = False


@dataclass(frozen=True)
class MenuAction:
    key: str
    title: str
    argv: tuple[str, ...]
    fields: tuple[PromptField, ...] = ()
    confirm_apply: bool = False


@dataclass(frozen=True)
class MenuSection:
    id: str
    title: str
    description: str
    actions: tuple[MenuAction, ...] = ()
    direct_argv: tuple[str, ...] = ()


SECTIONS: tuple[MenuSection, ...] = (
    MenuSection(
        id="setup",
        title="Setup & onboarding",
        description="Guided setup wizard, hooks, secrets, Terraform infra, and knowledge index",
        actions=(
            MenuAction("wizard", "Guided setup wizard (local-dev, fork-agents, full-cloud)", ("setup", "wizard")),
            MenuAction("verify", "Verify setup profile", ("setup", "verify"), fields=(
                PromptField("--profile", "Profile", default="local-dev", choices=("local-dev", "fork-agents", "full-cloud")),
            )),
            MenuAction("hooks", "Install Git hooks (.githooks)", ("setup", "hooks")),
            MenuAction("knowledge", "Refresh knowledge indexes (agentctl + Repowise)", ("setup", "knowledge", "refresh")),
            MenuAction("secrets", "List or rotate registry secrets", ("setup", "secrets"), fields=(
                PromptField("", "Secret names (space-separated, empty lists registry)", positional=True),
                PromptField("--group", "Or secret group after a leak (empty for none)"),
            ), confirm_apply=True),
            MenuAction("infra-github", "Plan/apply GitHub infrastructure", ("setup", "infra", "github"), confirm_apply=True),
            MenuAction("infra-gcp", "Plan/apply Firebase/GCP infrastructure", ("setup", "infra", "gcp"), fields=(
                PromptField("--env", "Environment", default="production"),
            ), confirm_apply=True),
        ),
    ),
    MenuSection(
        id="run",
        title="Run & build app",
        description="Run in Chrome/dev/prod, Widgetbook, builds, emulators, seed, and version bump",
        actions=(
            MenuAction("chrome", "Run web app in Chrome with local emulators", ("run", "chrome")),
            MenuAction("web", "Golden path: emulators + web build + serve (for E2E)", ("run", "web")),
            MenuAction("dev", "Run development flavor with local emulators", ("run", "dev")),
            MenuAction("widgetbook", "Run Widgetbook catalog in Chrome", ("run", "widgetbook")),
            MenuAction("emulators-start", "Start Firebase emulators", ("run", "emulators", "start")),
            MenuAction("emulators-stop", "Stop Firebase emulators", ("run", "emulators", "stop")),
            MenuAction("build-web", "Build web app locally", ("run", "build", "web")),
            MenuAction("version-bump", "Bump app version (dry-run first)", ("run", "version-bump"), fields=(
                PromptField("", "Part", required=True, default="patch", choices=("major", "minor", "patch"), positional=True),
            ), confirm_apply=True),
        ),
    ),
    MenuSection(
        id="check",
        title="Check & test",
        description="Local checks, CI groups, analyze, format, tests, locales, and docs build",
        actions=(
            MenuAction("all", "Run full local check pipeline (cached)", ("check",)),
            MenuAction("ci", "Run local CI for changed files", ("check", "ci")),
            MenuAction("test", "Run CI-selected Dart tests", ("check", "test")),
            MenuAction("rules", "Run Firestore security rules tests", ("check", "rules")),
            MenuAction("locales", "Check localization keys", ("check", "locales", "check")),
            MenuAction("docs", "Build and check docs site locally", ("check", "docs")),
            MenuAction("clean", "Clean Flutter build artifacts and caches", ("check", "clean")),
        ),
    ),
    MenuSection(
        id="work",
        title="Worktrees & git",
        description="Create worktrees, git bisect, preflight, push, and PR review thread helpers",
        actions=(
            MenuAction("worktree", "Create a new worktree from origin/develop", ("work", "worktree"), fields=(
                PromptField("", "Issue number or branch name", required=True, positional=True),
            )),
            MenuAction("preflight", "Run git preflight checks", ("work", "preflight")),
            MenuAction("push", "Check and push current branch", ("work", "push")),
            MenuAction("sync-pr", "Rebase current PR with its base branch", ("work", "sync-pr")),
            MenuAction("active-comment", "Show next unresolved PR review comment", ("work", "comments", "active")),
        ),
    ),
    MenuSection(
        id="pr",
        title="PR & merge gate",
        description="Manual merge, merge gate pass, validation, review dispatch, and switches",
        actions=(
            MenuAction("merge", "Manual PR merge (dry-run first)", ("pr", "merge"), fields=(
                PromptField("--pr", "PR number", required=True),
            ), confirm_apply=True),
            MenuAction("gate", "Run one merge-gate reconcile pass (dry-run first)", ("pr", "gate"), confirm_apply=True),
            MenuAction("validate", "Dispatch full Validation workflow", ("pr", "validate"), fields=(
                PromptField("--ref", "Branch (empty: current)"),
            )),
            MenuAction("review", "Dispatch adaptive agent review on a PR", ("pr", "review"), fields=(
                PromptField("--pr", "PR number", required=True),
            )),
            MenuAction("auto-merge", "Switch AUTO_MERGE on/off", ("pr", "auto-merge"), fields=(
                PromptField("", "Mode", required=True, default="off", choices=("on", "off"), positional=True),
            )),
        ),
    ),
    MenuSection(
        id="deploy",
        title="Deploy & release",
        description="Firebase Hosting, Firestore rules, Remote Config, release promotion, and monitoring",
        actions=(
            MenuAction("web", "Build and deploy web app locally (plan first)", ("deploy", "web"), fields=(
                PromptField("--env", "Environment", required=True, default="production"),
                PromptField("--target", "Target", default="live", choices=("live", "preview")),
                PromptField("--channel", "Channel (empty: default)"),
            ), confirm_apply=True),
            MenuAction("rules", "Deploy firestore.rules (dry-run first)", ("deploy", "rules"), fields=(
                PromptField("--env", "Environment", required=True, default="production"),
            ), confirm_apply=True),
            MenuAction("remote-config", "Publish missing Remote Config keys (plan first)", ("deploy", "remote-config", "publish"), fields=(
                PromptField("--env", "Environment", required=True, default="test", choices=("test", "production")),
            ), confirm_apply=True),
            MenuAction("promote", "Fast-forward a release channel (dry-run first)", ("deploy", "promote"), fields=(
                PromptField("--channel", "Channel", required=True, choices=("daily", "weekly", "stable")),
                PromptField("--source", "Source branch (empty: default)"),
            ), confirm_apply=True),
            MenuAction("monitor", "Probe live site and run fault intake (dry-run first)", ("deploy", "monitor"), fields=(
                PromptField("--url", "URL (empty: MONITOR_TARGET_URL)"),
            ), confirm_apply=True),
            MenuAction("poll", "Poll environment usage against level limits", ("deploy", "poll"), fields=(
                PromptField("--env", "Environment", required=True, default="production"),
            )),
        ),
    ),
    MenuSection(
        id="agents",
        title="Agents & telemetry",
        description="Agent system health, quota usage, sessions, skills, workflows, and stats",
        actions=(
            MenuAction("status", "Show agent system health", ("agents", "status")),
            MenuAction("usage", "Show harness quota and usage overview", ("agents", "usage", "--overview")),
            MenuAction("skills-check", "Validate skill catalog projections", ("agents", "skills", "check")),
            MenuAction("skills-sync", "Sync skill catalog projections", ("agents", "skills", "sync")),
            MenuAction("heal", "Run agentctl heal", ("agents", "heal")),
            MenuAction("audit", "Dispatch nightly agent-system audit", ("agents", "audit")),
        ),
    ),
    MenuSection(
        id="doctor",
        title="Doctor & human menu",
        description="Unified health check and full manual-processes / pipeline-bypass menu",
        actions=(
            MenuAction("doctor-local", "Run doctor (local-dev profile)", ("doctor", "--profile", "local-dev")),
            MenuAction("doctor-cloud", "Run doctor (full-cloud profile)", ("doctor", "--profile", "full-cloud")),
            MenuAction("human-menu", "Open full manual processes & pipeline bypass menu", ("doctor", "menu", "--interactive")),
            MenuAction("human-list", "Print manual processes & bypasses as plain text", ("doctor", "menu")),
        ),
    ),
)


def _ask(prompt: str, default: str = "") -> str:
    suffix = f" [{default}]" if default else ""
    return input(f"  {prompt}{suffix}: ").strip() or default


def _collect_fields(fields: tuple[PromptField, ...]) -> list[str] | None:
    collected: list[str] = []
    for field in fields:
        label = f"{field.prompt} ({'/'.join(field.choices)})" if field.choices else field.prompt
        while True:
            value = _ask(label, field.default)
            if field.choices and value and value not in field.choices:
                print(f"  choose one of: {', '.join(field.choices)}")
                continue
            if field.required and not value:
                if _ask("Required. Cancel this action? [y/N]").lower().startswith("y"):
                    return None
                continue
            if value:
                if field.positional:
                    collected.extend(shlex.split(value))
                else:
                    collected.extend([field.flag, value])
            break
    return collected


def _invoke_cli(root: Path, cli_args: list[str]) -> int:
    exe = str(root / "foodsavr")
    cmd = [exe, *cli_args]
    print(f"\n  $ ./foodsavr {shlex.join(cli_args)}\n", flush=True)
    return subprocess.run(cmd, cwd=root, check=False).returncode


def _run_action(root: Path, action: MenuAction) -> None:
    extra = _collect_fields(action.fields)
    if extra is None:
        return
    base_args = [*action.argv, *extra]
    code = _invoke_cli(root, base_args)
    if code == 0 and action.confirm_apply:
        if _ask("Dry run succeeded. Run for real with --apply? [y/N]").lower().startswith("y"):
            code = _invoke_cli(root, [*base_args, "--apply"])
    print(f"\n  exit {code}")


def run_interactive(root: Path) -> int:
    """Launch the interactive FoodSavr developer CLI menu on a TTY."""
    if not is_interactive_tty():
        print("foodsavr: interactive mode requires a TTY (pass --help for non-interactive usage).", file=sys.stderr)
        return 2

    while True:
        branch = current_branch(root)
        print(f"\nFoodSavr CLI  ({root.name} @ {branch})\n")
        for idx, section in enumerate(SECTIONS, 1):
            print(f"  {idx}) {section.id:<10} {section.title} -- {section.description}")
        print()
        try:
            choice = input("Choose a section (number, name, or q to quit): ").strip().lower()
        except (EOFError, KeyboardInterrupt):
            print()
            return 0
        if choice in {"", "q", "quit", "exit"}:
            return 0

        selected = next(
            (s for idx, s in enumerate(SECTIONS, 1) if choice in {str(idx), s.id}),
            None,
        )
        if selected is None:
            print(f"  Unknown choice '{choice}'.")
            continue

        if selected.direct_argv:
            _invoke_cli(root, list(selected.direct_argv))
            continue

        while True:
            print(f"\n  {selected.title}\n")
            for idx, action in enumerate(selected.actions, 1):
                print(f"    {idx}) {action.title}")
            print()
            try:
                sub = input("  Choose an action (number, name, b for back, q to quit): ").strip().lower()
            except (EOFError, KeyboardInterrupt):
                print()
                return 0
            if sub in {"", "b", "back"}:
                break
            if sub in {"q", "quit", "exit"}:
                return 0
            chosen_action = next(
                (a for idx, a in enumerate(selected.actions, 1) if sub in {str(idx), a.key}),
                None,
            )
            if chosen_action is None:
                print(f"  Unknown action '{sub}'.")
                continue
            _run_action(root, chosen_action)
            try:
                input("\n  Press Enter to continue.")
            except (EOFError, KeyboardInterrupt):
                print()
                return 0
