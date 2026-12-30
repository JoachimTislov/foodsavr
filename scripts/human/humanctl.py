#!/usr/bin/env python3
"""`./foodsavr doctor menu`: one menu for every manual process and pipeline bypass.

The menu has two sources and nothing else, so it cannot go stale:
  * scripts/human/menu.toml      `./foodsavr` CLI commands (setup, infra, secrets, every bypass)
  * scripts/human/<domain>/*.sh  discovered from their headers

  humanctl.py --list    plain text menu (agents, docs; no terminal needed)
  humanctl.py           interactive menu (terminal only, like scripts/human/*.sh)
  humanctl.py --check   verify that every entry resolves to a foodsavr command or script
"""

from __future__ import annotations

import argparse
import json
import re
import shlex
import subprocess
import sys
import tomllib
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HUMAN = ROOT / "scripts/human"
MENU = HUMAN / "menu.toml"
GUARD_MESSAGE = (
    "scripts/human: interactive only; run it yourself in a terminal "
    "(`./foodsavr doctor menu` prints the plain-text menu)"
)


@dataclass(frozen=True)
class Var:
    flag: str
    prompt: str
    required: bool = False
    default: str = ""
    choices: tuple[str, ...] = ()
    positional: bool = False
    bool_flag: bool = False


@dataclass(frozen=True)
class Entry:
    id: str
    group: str
    title: str
    kind: str  # cli | script
    target: str  # foodsavr command path (e.g. "pr merge"), or script path relative to root
    step: str = ""
    needs: str = ""
    vars: tuple[Var, ...] = ()
    dry_args: str = ""
    apply_args: str = ""
    args: str = ""


@dataclass
class Registry:
    groups: list[tuple[str, str]]
    entries: list[Entry]
    excluded: list[str] = field(default_factory=list)


def load_registry(path: Path = MENU) -> Registry:
    data = tomllib.loads(path.read_text(encoding="utf-8"))
    groups = [(g["id"], g["title"]) for g in data.get("group", [])]
    entries = []
    for raw in data.get("entry", []):
        kind = "script" if "script" in raw else "cli"
        target = raw.get("script") or raw["command"]
        entries.append(
            Entry(
                id=raw["id"],
                group=raw["group"],
                title=raw["title"],
                kind=kind,
                target=target,
                args=raw.get("args", ""),
                step=raw.get("step", ""),
                needs=raw.get("needs", ""),
                vars=tuple(
                    Var(
                        flag=v.get("flag", ""),
                        prompt=v.get("prompt", v.get("flag", "")),
                        required=bool(v.get("required", False)),
                        default=v.get("default", ""),
                        choices=tuple(v.get("choices", ())),
                        positional=bool(v.get("positional", False)),
                        bool_flag=bool(v.get("bool_flag", False)),
                    )
                    for v in raw.get("vars", [])
                ),
                dry_args=raw.get("dry_args", ""),
                apply_args=raw.get("apply_args", ""),
            )
        )
    return Registry(groups, entries, list(data.get("excluded", [])))


def script_header(text: str) -> dict[str, str]:
    """`# Key: value` lines of a script's leading comment block, with `#   ` continuations."""
    fields: dict[str, str] = {}
    current = ""
    for line in text.splitlines()[:40]:
        if not line.startswith("#"):
            if fields:
                break
            continue
        match = re.match(r"^# (Intent|Domain|Area|Secrets|Why human):\s*(.*)$", line)
        if match:
            current = match.group(1)
            fields[current] = match.group(2).strip()
        elif current and re.match(r"^#\s{2,}\S", line):
            fields[current] += " " + line[1:].strip()
        else:
            current = ""
    return fields


def discover_scripts(human: Path = HUMAN, root: Path = ROOT) -> list[Entry]:
    entries = []
    for script in sorted(human.glob("*/*.sh")):
        header = script_header(script.read_text(encoding="utf-8"))
        domain = script.parent.name
        name = script.stem
        intent = header.get("Intent") or name.split("-", 1)[0]
        area = header.get("Area") or name.split("-", 1)[-1]
        entries.append(
            Entry(
                id=f"{domain}/{name}",
                group="scripts",
                kind="script",
                title=f"{intent.capitalize()} {domain} {area}".replace("-", " "),
                target=script.relative_to(root).as_posix(),
                needs=header.get("Why human", ""),
            )
        )
    return entries


def all_entries(registry: Registry | None = None) -> list[Entry]:
    registry = registry or load_registry()
    return [*registry.entries, *discover_scripts()]


def command(entry: Entry, values: list[tuple[Var, str]], extra: tuple[str, ...] = ()) -> list[str]:
    """Argv that runs an entry: `./foodsavr <cmd> ...` or `bash <script>`."""
    if entry.kind == "script":
        return ["bash", entry.target, *shlex.split(entry.args)]
    argv = ["./foodsavr", *shlex.split(entry.target), *shlex.split(entry.args)]
    for var, value in values:
        if not value:
            continue
        if var.bool_flag:
            if value.lower() in {"1", "y", "yes", "true"}:
                argv.append(var.flag)
        elif var.positional:
            argv.extend(shlex.split(value))
        else:
            argv.extend([var.flag, value])
    argv.extend(extra)
    return argv


def _format_var_usage(var: Var) -> str:
    placeholder = "|".join(var.choices) if var.choices else (var.flag.lstrip("-") or "value")
    if var.bool_flag:
        return f"[{var.flag}]"
    if var.positional:
        return f"<{placeholder}>" if var.required else f"[{placeholder}]"
    return f"{var.flag} <{placeholder}>" if var.required else f"[{var.flag} <{placeholder}>]"


def render_list(registry: Registry, entries: list[Entry]) -> str:
    lines = ["Manual processes and pipeline bypasses (run `./foodsavr doctor menu --interactive` for the menu)", ""]
    width = max((len(e.id) for e in entries), default=0) + 2
    for group_id, title in registry.groups:
        members = [e for e in entries if e.group == group_id]
        if not members:
            continue
        lines.append(title)
        for entry in members:
            if entry.kind == "script":
                usage = " ".join(["bash", entry.target, entry.args]).strip()
            else:
                parts = ["./foodsavr", entry.target]
                if entry.args:
                    parts.append(entry.args)
                for var in entry.vars:
                    parts.append(_format_var_usage(var))
                flag = entry.apply_args or entry.dry_args
                if flag:
                    parts.append(f"[{flag}]")
                usage = " ".join(parts)
            lines.append(f"  {entry.id:<{width}}{entry.title}")
            lines.append(f"  {'':<{width}}{usage}")
            label = "why you" if entry.kind == "script" else "needs"
            detail = [f"bypasses {entry.step}" if entry.step else "", f"{label}: {entry.needs}" if entry.needs else ""]
            lines.append(f"  {'':<{width}}{'; '.join(d for d in detail if d)}")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


# --- consistency checks (used by the tests and `--check`) --------------------


def _load_cli_module():
    cli_dir = str(ROOT / "scripts/cli")
    if cli_dir not in sys.path:
        sys.path.insert(0, cli_dir)
    import foodsavr  # type: ignore

    return foodsavr


def cli_commands() -> set[str]:
    """All registered command paths in `./foodsavr`."""
    return _load_cli_module().registered_command_paths()


def declared_bypass_commands() -> list[str]:
    """All pipeline bypass commands declared by `./foodsavr`."""
    return list(_load_cli_module().BYPASS_COMMANDS)


def check_entries(registry: Registry, entries: list[Entry], commands: set[str], root: Path = ROOT) -> list[str]:
    errors: list[str] = []
    group_ids = {g for g, _ in registry.groups}
    seen: set[str] = set()
    for entry in entries:
        if entry.id in seen:
            errors.append(f"duplicate id {entry.id}")
        seen.add(entry.id)
        if entry.group not in group_ids:
            errors.append(f"{entry.id}: unknown group {entry.group}")
        if entry.kind == "cli" and entry.target not in commands:
            errors.append(f"{entry.id}: CLI command '{entry.target}' does not exist")
        if entry.kind == "script":
            script = root / entry.target
            if not script.is_file():
                errors.append(f"{entry.id}: script {entry.target} does not exist")
            elif not script.stat().st_mode & 0o111:
                errors.append(f"{entry.id}: script {entry.target} is not executable")
    listed = {e.target for e in entries if e.kind == "cli"}
    for bypass_cmd in declared_bypass_commands():
        if bypass_cmd not in listed and bypass_cmd not in registry.excluded:
            errors.append(f"bypass command '{bypass_cmd}' is not in scripts/human/menu.toml")
    return errors


# --- status and the interactive menu -----------------------------------------


def capture(cmd: list[str], timeout: int = 90) -> str | None:
    try:
        out = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return out.stdout if out.stdout.strip() else None


def status_lines(profile: str = "full-cloud") -> list[str]:
    """What is missing, from `setupctl verify` and `agentctl status` (the tools that know)."""
    lines: list[str] = []
    verify = capture(["python3", "scripts/setup/setupctl.py", "verify", "--profile", profile, "-o", "json"])
    if verify:
        try:
            for check in json.loads(verify).get("checks", []):
                if not check.get("ok"):
                    lines.append(f"setup: {check['name']}: {check['detail']} -> {check['remediation']}")
        except ValueError:
            lines.append("setup: could not read `setupctl verify` output")
    status = capture(["scripts/agents/agentctl", "status", "-o", "json"])
    if status:
        try:
            for item in json.loads(status).get("status", {}).get("reconcile", {}).get("owner", []):
                lines.append(f"owner: {item['component']}: {item['action']}")
        except (ValueError, AttributeError):
            lines.append("owner: could not read `agentctl status` output")
    return lines


def ask(prompt: str, default: str = "") -> str:
    suffix = f" [{default}]" if default else ""
    reply = input(f"  {prompt}{suffix}: ").strip()
    return reply or default


def collect(entry: Entry) -> list[tuple[Var, str]] | None:
    values: list[tuple[Var, str]] = []
    for var in entry.vars:
        label = f"{var.prompt} ({'/'.join(var.choices)})" if var.choices else var.prompt
        while True:
            value = ask(label, var.default)
            if var.choices and value and value not in var.choices:
                print(f"  choose one of: {', '.join(var.choices)}")
                continue
            if var.required and not value:
                if ask("Required. Cancel this entry? [y/N]").lower().startswith("y"):
                    return None
                continue
            values.append((var, value))
            break
    return values


def run_entry(entry: Entry) -> None:
    values = collect(entry)
    if values is None:
        return
    extra = tuple(shlex.split(entry.dry_args)) if entry.dry_args else ()
    cmd = command(entry, values, extra)
    print(f"\n  $ {shlex.join(cmd)}\n", flush=True)
    code = subprocess.run(cmd, cwd=ROOT).returncode
    if code == 0 and entry.apply_args:
        label = "Applied only after your yes"
        if ask(f"{label}. Run it for real with {entry.apply_args}? [y/N]").lower().startswith("y"):
            cmd = command(entry, values, tuple(shlex.split(entry.apply_args)))
            print(f"\n  $ {shlex.join(cmd)}\n", flush=True)
            code = subprocess.run(cmd, cwd=ROOT).returncode
    print(f"\n  exit {code}")


def interactive() -> int:
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        print(GUARD_MESSAGE, file=sys.stderr)
        return 2
    registry = load_registry()
    entries = all_entries(registry)
    print("\n  Checking what is missing (setup verify, agent status)...", flush=True)
    missing = status_lines()
    while True:
        print("\033[2J\033[H", end="")
        print("\n  FoodSavr: manual processes and pipeline bypasses\n")
        if missing:
            print("  Missing or needing you:")
            for line in missing:
                print(f"    - {line}")
        else:
            print("  Nothing reported missing.")
        print()
        numbered: list[Entry] = []
        for group_id, title in registry.groups:
            members = [e for e in entries if e.group == group_id]
            if not members:
                continue
            print(f"  {title}")
            for entry in members:
                numbered.append(entry)
                note = f"  [bypasses {entry.step}]" if entry.step else ""
                print(f"   {len(numbered):>2}) {entry.title}{note}")
            print()
        try:
            choice = input("  Number, id, r to refresh status, q to quit: ").strip()
        except EOFError:
            return 0
        if choice in {"q", "quit", ""}:
            return 0
        if choice == "r":
            missing = status_lines()
            continue
        chosen = next((e for i, e in enumerate(numbered, 1) if choice in {str(i), e.id}), None)
        if chosen is None:
            input("  Unknown choice. Press Enter.")
            continue
        run_entry(chosen)
        input("\n  Press Enter to return to the menu.")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--list", action="store_true", help="print the menu as plain text")
    parser.add_argument("--check", action="store_true", help="verify every entry resolves; exit 1 on problems")
    args = parser.parse_args(argv)
    registry = load_registry()
    entries = all_entries(registry)
    if args.check:
        errors = check_entries(registry, entries, cli_commands())
        print("\n".join(errors) if errors else f"{len(entries)} menu entries resolve.")
        return 1 if errors else 0
    if args.list:
        print(render_list(registry, entries), end="")
        return 0
    return interactive()


if __name__ == "__main__":
    sys.exit(main())
