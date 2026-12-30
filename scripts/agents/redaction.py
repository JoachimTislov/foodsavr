"""Deterministic secret redaction for agent telemetry and registry-backed values.

Stdlib only. Never prints secret values; callers report rule names only.
"""

from __future__ import annotations

import re
import subprocess
import tomllib
from collections import Counter
from pathlib import Path
from typing import Any, Mapping

MIN_SECRET_LENGTH = 8
PLACEHOLDER = r"(?!\[REDACTED)"
EMAIL_RE = re.compile(r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9][A-Za-z0-9.\-]*\.[A-Za-z]{2,}")
FILE_TLDS = {"png", "jpg", "jpeg", "gif", "svg", "webp", "ico", "css", "js", "ts", "json"}

# (name, pattern, replacement). Order matters: specific vendors before generic shapes.
PATTERNS: list[tuple[str, re.Pattern[str], str]] = [
    ("pem-private-key", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----", re.S), "[REDACTED:pem-private-key]"),
    ("github-token", re.compile(r"(?<![A-Za-z0-9])(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})"), "[REDACTED:github-token]"),
    ("anthropic-key", re.compile(r"(?<![A-Za-z0-9])sk-ant-[A-Za-z0-9_\-]{10,}"), "[REDACTED:anthropic-key]"),
    ("openai-key", re.compile(r"(?<![A-Za-z0-9])sk-(?:proj-)?[A-Za-z0-9_\-]{20,}"), "[REDACTED:openai-key]"),
    ("slack-token", re.compile(r"(?<![A-Za-z0-9])xox[abposr]-[A-Za-z0-9-]{10,}"), "[REDACTED:slack-token]"),
    ("aws-access-key", re.compile(r"(?<![A-Za-z0-9])AKIA[0-9A-Z]{16}(?![A-Za-z0-9])"), "[REDACTED:aws-access-key]"),
    ("google-oauth-token", re.compile(r"(?<![A-Za-z0-9])ya29\.[A-Za-z0-9_\-]{20,}"), "[REDACTED:google-oauth-token]"),
    ("google-api-key", re.compile(r"(?<![A-Za-z0-9])AIza[0-9A-Za-z_\-]{35}"), "[REDACTED:google-api-key]"),
    ("jwt", re.compile(r"(?<![A-Za-z0-9_\-])eyJ[A-Za-z0-9_\-]{8,}\.eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"), "[REDACTED:jwt]"),
    ("bearer-token", re.compile(r"(?i)\bBearer\s+" + PLACEHOLDER + r"[A-Za-z0-9._~+/\-]{16,}=*"), "Bearer [REDACTED:bearer-token]"),
    ("secret-assignment", re.compile(r"\b([A-Z0-9_]*(?:TOKEN|SECRET|PASSWORD|PASSWD|API_KEY|PRIVATE_KEY|CREDENTIAL)[A-Z0-9_]*)=[\"']?" + PLACEHOLDER + r"[^\s'\"`]{6,}"),
     r"\1=[REDACTED:secret-assignment]"),
]
EMAIL_RULE = "email"


def email_is_exempt(address: str) -> bool:
    local, _, domain = address.lower().rpartition("@")
    return (local.startswith(("noreply", "no-reply")) or local == "git" or domain.endswith("users.noreply.github.com")
            or domain.rsplit(".", 1)[-1] in FILE_TLDS)


class Redactor:
    """Deterministic redaction of registry secrets and known secret shapes."""

    def __init__(self, secrets: Mapping[str, str] | None = None, patterns: list[tuple[str, re.Pattern[str], str]] | None = None) -> None:
        values = {name: value for name, value in (secrets or {}).items() if len(value) >= MIN_SECRET_LENGTH}
        self.secrets = sorted(values.items(), key=lambda item: (-len(item[1]), item[0]))
        self.patterns = PATTERNS if patterns is None else patterns
        self.counts: Counter[str] = Counter()

    def text(self, value: str) -> str:
        for name, secret in self.secrets:
            if secret in value:
                self.counts[f"registry:{name}"] += value.count(secret)
                value = value.replace(secret, f"[REDACTED:{name}]")
        for name, pattern, replacement in self.patterns:
            value, count = pattern.subn(replacement, value)
            if count:
                self.counts[name] += count

        def mail(match: re.Match[str]) -> str:
            if email_is_exempt(match.group(0)):
                return match.group(0)
            self.counts[EMAIL_RULE] += 1
            return "[REDACTED:email]"

        return EMAIL_RE.sub(mail, value)

    def scan(self, value: str) -> list[str]:
        """Rules that still match (after redaction this must be empty)."""
        hits = [f"registry:{name}" for name, secret in self.secrets if secret in value]
        hits += [name for name, pattern, _ in self.patterns if pattern.search(value)]
        if any(not email_is_exempt(m.group(0)) for m in EMAIL_RE.finditer(value)):
            hits.append(EMAIL_RULE)
        return hits

    def json_value(self, value: Any) -> Any:
        if isinstance(value, str):
            return self.text(value)
        if isinstance(value, list):
            return [self.json_value(item) for item in value]
        if isinstance(value, dict):
            return {self.text(str(key)): self.json_value(item) for key, item in value.items()}
        return value


def parse_env_file(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return values
    for line in lines:
        match = re.match(r"^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$", line)
        if match:
            value = match.group(2).strip()
            if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
                value = value[1:-1]
            values[match.group(1)] = value
    return values


def env_files(root: Path) -> list[Path]:
    files = [root / ".env"]
    try:
        common = subprocess.run(["git", "-C", str(root), "rev-parse", "--git-common-dir"], capture_output=True, text=True,
                                timeout=10, stdin=subprocess.DEVNULL, check=False).stdout.strip()
        if common:
            main = ((root / common).resolve().parent / ".env")
            if main not in files:
                files.append(main)
    except (OSError, subprocess.SubprocessError):
        pass
    return files


def registry_secrets(registry: Path, environ: Mapping[str, str], files: list[Path]) -> dict[str, str]:
    """Values of non-public secrets named in the registry, from the environment and .env files."""
    try:
        names = {name: spec for name, spec in tomllib.loads(registry.read_text(encoding="utf-8")).get("secrets", {}).items()
                 if not spec.get("public", False)}
    except (OSError, tomllib.TOMLDecodeError):
        return {}
    found: dict[str, str] = {}
    for path in files:
        for name, value in parse_env_file(path).items():
            if name in names and len(value) >= MIN_SECRET_LENGTH:
                found.setdefault(name, value)
    for name in names:
        value = environ.get(name, "")
        if len(value) >= MIN_SECRET_LENGTH:
            found[name] = value
    return found
