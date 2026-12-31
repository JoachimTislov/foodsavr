#!/usr/bin/env python3
"""Flag issues that look agent-authored but carry no Agent-Session footer (#1194).

Runs on issue `opened`/`edited` (`.github/workflows/issue-attribution.yml`).
GitHub cannot reject an issue, so this detects and flags instead: it labels
`attribution/missing` and comments once. Exemptions: a valid footer (session id
or `none (human)`), a bot author, and bodies that do not look agent-authored.
Exits 0 in every resolved case; a failure means the check itself is broken.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "agents"))
import traceability as tr  # noqa: E402

LABEL = "attribution/missing"
MARKER = "<!-- attribution-check -->"
CONVENTIONAL_TITLE_RE = re.compile(r"^[a-z]+(!?)(\([a-z0-9/-]+\))?!?: .+")
CRITERIA_RE = re.compile(r"^\s*\d+\.\s+\S", re.M)
SKELETON_RE = re.compile(r"^##\s+(?:Goal|Acceptance criteria|Requirements?|Objective)\s*$", re.M | re.I)
BOT_AUTHOR_RE = re.compile(r"\[bot\]$|^github-actions$", re.I)


def gh(*args: str, input_text: str | None = None) -> subprocess.CompletedProcess[str]:
    env = {**os.environ, "GH_PROMPT_DISABLED": "1", "NO_COLOR": "1"}
    return subprocess.run(["gh", *args], capture_output=True, text=True, input=input_text, env=env, check=False)


def looks_agent_authored(title: str, body: str) -> bool:
    """Body-shape heuristic from the issue skill; flags, never attributes."""
    return bool(CONVENTIONAL_TITLE_RE.match(title) and (CRITERIA_RE.search(body) or SKELETON_RE.search(body)))


def main() -> int:
    number = os.environ.get("ISSUE_NUMBER", "").strip()
    title = os.environ.get("ISSUE_TITLE", "")
    body = os.environ.get("ISSUE_BODY", "")
    author = os.environ.get("ISSUE_AUTHOR", "")
    if not number:
        raise SystemExit("ISSUE_NUMBER is required")
    check = tr.check_issue(body, env={"GITHUB_ACTIONS": "false"})
    exempt = check["ok"] or bool(BOT_AUTHOR_RE.search(author)) or not looks_agent_authored(title, body)
    if exempt:
        labeled = json.loads((gh("issue", "view", number, "--json", "labels") or "{}").stdout or "{}")
        if LABEL in [l.get("name") for l in labeled.get("labels", [])]:
            gh("issue", "edit", number, "--remove-label", LABEL)
        return 0
    gh("label", "create", LABEL, "--color", "D93F0B", "--description",
       "Looks agent-authored but carries no Agent-Session footer", "--force")
    gh("issue", "edit", number, "--add-label", LABEL)
    comments = json.loads((gh("issue", "view", number, "--json", "comments") or "{}").stdout or "{}")
    if not any(MARKER in (c.get("body") or "") for c in comments.get("comments", [])):
        comment = (
            f"{MARKER}\n"
            "This issue looks agent-authored (Conventional Commit title, numbered acceptance criteria) "
            "but carries no `Agent-Session: <harness>:<id>` footer. Add the footer, or "
            "`Agent-Session: none (human)` if a human authored it, and the label is removed. "
            "Attribution convention: AGENTS.md and #1194.\n")
        gh("issue", "comment", number, "--body-file", "-", input_text=comment)
    print(f"flagged issue #{number}: no Agent-Session footer and the body looks agent-authored")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
