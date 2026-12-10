#!/usr/bin/env python3
"""Detect agent-shell chpwd/ls/cd aliases that can block on inherited stdin (#648)."""

from __future__ import annotations

import os
import re
import subprocess
from pathlib import Path
from typing import Any

FIX = (
    "Run every command with an absolute path and `< /dev/null`. "
    "Use `git switch` / `git switch -c` for branches. "
    "Bound long `git commit`/`git push` and test suites with `timeout` "
    "(for example `timeout 5m python3 /abs/path/tests.py < /dev/null`)."
)

STDIN_LISTERS = ("eza", "exa", "lsd", "colorls")
HOOK_RE = re.compile(
    r"(?:add-zsh-hook\s+chpwd|\bchpwd(?:_functions)?\b|\balias\s+(?:ls|cd)=|"
    + "|".join(STDIN_LISTERS)
    + r")",
    re.I,
)
ALIAS_RE = re.compile(rf"\balias\s+(ls|cd)=(['\"]?)(.*)\2")
PROBE_TIMEOUT = 5


def _rc_files(home: Path, zdotdir: Path | None) -> list[Path]:
    roots = [zdotdir] if zdotdir else []
    roots.append(home)
    names = (".zshrc", ".zshenv", ".zprofile", ".zlogin", ".bashrc", ".bash_profile")
    seen: set[Path] = set()
    files: list[Path] = []
    for root in roots:
        for name in names:
            path = root / name
            if path in seen or not path.is_file():
                continue
            seen.add(path)
            files.append(path)
    return files


def _findings_from_text(text: str, source: str) -> list[dict[str, str]]:
    findings: list[dict[str, str]] = []
    if re.search(r"\bchpwd(?:_functions)?\b|add-zsh-hook\s+chpwd", text, re.I):
        findings.append({"kind": "chpwd", "source": source, "detail": "chpwd hook can run on cd"})
    for match in ALIAS_RE.finditer(text):
        name, _, body = match.group(1), match.group(2), match.group(3)
        if any(tool in body for tool in STDIN_LISTERS) or name == "cd":
            findings.append({
                "kind": f"{name}-alias",
                "source": source,
                "detail": f"alias {name}='{body}' can read stdin",
            })
    if not findings and HOOK_RE.search(text) and any(tool in text for tool in STDIN_LISTERS):
        findings.append({"kind": "lister", "source": source, "detail": "directory lister may run on cd or ls"})
    return findings


def probe_rc_files(*, home: Path | None = None, zdotdir: Path | None = None) -> list[dict[str, str]]:
    home = home or Path(os.environ.get("HOME") or Path.home())
    env_zdot = os.environ.get("ZDOTDIR")
    zdotdir = zdotdir or (Path(env_zdot).expanduser() if env_zdot else None)
    findings: list[dict[str, str]] = []
    for path in _rc_files(home, zdotdir):
        try:
            text = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        findings.extend(_findings_from_text(text, str(path)))
    return findings


def probe_live_shell(*, shell: str | None = None, env: dict[str, str] | None = None) -> list[dict[str, str]]:
    """Run a bounded, stdin-closed interactive dump. A timeout is itself a finding."""
    shell = shell or (env or os.environ).get("SHELL") or "/bin/zsh"
    name = Path(shell).name
    if name not in {"zsh", "bash"}:
        return []
    if name == "zsh":
        script = (
            "print -r -- ALIAS_LS=${aliases[ls]-}; print -r -- ALIAS_CD=${aliases[cd]-}; "
            "print -r -- CHPWD_FN=${functions[chpwd]+set}; "
            "print -r -- CHPWD_HOOKS=${(j:,:)chpwd_functions}"
        )
        argv = [shell, "-ic", script]
    else:
        script = "alias ls; alias cd; type ls; type cd"
        argv = [shell, "-ic", script]
    try:
        result = subprocess.run(
            argv,
            capture_output=True,
            text=True,
            timeout=PROBE_TIMEOUT,
            stdin=subprocess.DEVNULL,
            env=env or os.environ,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return [{"kind": "hang", "source": shell, "detail": f"{name} -ic probe timed out after {PROBE_TIMEOUT}s (stdin hook)"}]
    except OSError:
        return []
    output = f"{result.stdout}\n{result.stderr}"
    findings: list[dict[str, str]] = []
    if re.search(r"CHPWD_FN=set|CHPWD_HOOKS=.+", output):
        findings.append({"kind": "chpwd", "source": shell, "detail": "interactive chpwd hook is defined"})
    for line in output.splitlines():
        lowered = line.lower()
        if any(tool in lowered for tool in STDIN_LISTERS) and ("alias" in lowered or "alias_ls=" in lowered or "alias_cd=" in lowered):
            findings.append({"kind": "ls-alias", "source": shell, "detail": line.strip()})
    return findings


def probe(*, home: Path | None = None, zdotdir: Path | None = None, live: bool = True) -> dict[str, Any]:
    findings = probe_rc_files(home=home, zdotdir=zdotdir)
    if live:
        findings.extend(probe_live_shell())
    unique: list[dict[str, str]] = []
    seen: set[tuple[str, str]] = set()
    for item in findings:
        key = (item["kind"], item["source"])
        if key in seen:
            continue
        seen.add(key)
        unique.append(item)
    return {
        "ok": not unique,
        "findings": unique,
        "fix": FIX if unique else None,
    }
