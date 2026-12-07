"""GitGuardian follow-up (#635): a flagged secret never blocks a merge, but it is never ignored.

For each failed GitGuardian check on an open PR head or a long-lived branch, the merge
gate calls `follow_up`, which opens or updates one `risk/security` issue per PR or
branch. The issue names the PR or branch, the commit, file, line and detector, the
registered secret and its groups from `scripts/secrets/registry.toml`, and the rotation
command. A registered `public = true` value or a test fixture closes the issue with
the reason instead. The secret's value is never read into the issue: only the
registered name found on the flagged line is used.
"""

from __future__ import annotations

import base64
import hashlib
import json
import re
import tomllib
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable
from urllib.parse import quote

APP = "gitguardian"
LABEL = "risk/security"
MARKER = "gitguardian-followup"
FINGERPRINT = "gitguardian-findings"
REGISTRY_PATH = Path(__file__).resolve().parents[2] / "scripts/secrets/registry.toml"
FAILED = {"FAILURE", "ERROR", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE"}
FIXTURE_PATH = re.compile(
    r"(^|/)(test|tests|testdata|test_data|fixtures|__fixtures__|integration_test)/"
    r"|(^|/)test_[^/]*\.py$|_test\.(dart|py|go)$|\.(spec|test)\.[jt]sx?$"
)

Gh = Callable[..., str]


@dataclass(frozen=True)
class Subject:
    kind: str  # "pr" or "branch"
    ref: str  # "#123" or the branch name
    sha: str
    check_run_ids: tuple[int, ...]

    @property
    def key(self) -> str:
        return f"{self.kind}-{self.ref.lstrip('#')}"


@dataclass(frozen=True)
class Finding:
    path: str
    line: int | None
    detector: str
    commit: str


@dataclass(frozen=True)
class Assessment:
    finding: Finding
    secret: str | None
    groups: tuple[str, ...]
    dismiss: str | None  # reason the finding is not a leak


def failed_check_runs(contexts: list[dict[str, Any]]) -> list[int]:
    """Database IDs of failed GitGuardian check runs among GraphQL rollup contexts."""
    ids = []
    for c in contexts:
        app = ((c.get("checkSuite") or {}).get("app") or {}).get("slug")
        if c.get("__typename") == "CheckRun" and app == APP and c.get("conclusion") in FAILED and c.get("databaseId"):
            ids.append(int(c["databaseId"]))
    return ids


def branch_subject(branch: str, payload: dict[str, Any]) -> Subject | None:
    """Subject for a branch head from a REST `commits/{ref}/check-runs` payload, or None when clean."""
    runs = [
        r for r in payload.get("check_runs") or []
        if (r.get("app") or {}).get("slug") == APP and str(r.get("conclusion") or "").upper() in FAILED
    ]
    if not runs:
        return None
    return Subject("branch", branch, str(runs[0].get("head_sha") or ""), tuple(int(r["id"]) for r in runs))


def _clean(text: str) -> str:
    return re.sub(r"[`|\n\r<>]", " ", text).strip()[:100] or "unknown detector"


def parse_findings(annotations: list[dict[str, Any]], output_text: str, sha: str) -> list[Finding]:
    """Findings from check-run annotations, else from the summary table GitGuardian writes."""
    findings = [
        Finding(str(a["path"]), int(a["start_line"]) if a.get("start_line") else None, _clean(str(a.get("title") or "")), sha)
        for a in annotations
        if a.get("path")
    ]
    if findings:
        return findings
    for row in output_text.splitlines():
        cells = [cell.strip() for cell in row.strip().strip("|").split("|")]
        if len(cells) < 5 or not re.fullmatch(r"[0-9a-f]{7,40}", cells[3]):
            continue
        line = re.search(r"#(?:L|diff-[0-9a-f]+R)(\d+)", row)  # blob link or commit diff anchor
        findings.append(Finding(cells[4], int(line.group(1)) if line else None, _clean(cells[2]), cells[3]))
    return findings


def load_registry(path: Path = REGISTRY_PATH) -> dict[str, dict[str, Any]]:
    return tomllib.loads(path.read_text(encoding="utf-8"))["secrets"]


def _line(gh: Gh, repo: str, finding: Finding) -> str:
    if finding.line is None:
        return ""
    try:
        data = json.loads(gh("api", f"repos/{repo}/contents/{quote(finding.path)}?ref={finding.commit}"))
        text = base64.b64decode(data.get("content") or "").decode("utf-8", errors="replace")
    except (RuntimeError, ValueError, json.JSONDecodeError):
        return ""
    lines = text.splitlines()
    return lines[finding.line - 1] if 0 < finding.line <= len(lines) else ""


def assess(finding: Finding, line: str, registry: dict[str, dict[str, Any]]) -> Assessment:
    """Match the flagged line to registered secret names; never keep the line itself.

    Dismissed only when no registered private secret is on the line and the value is a
    test fixture or every matched name is registered `public = true`.
    """
    names = sorted(name for name in registry if re.search(rf"(?<![A-Z0-9_]){re.escape(name)}(?![A-Z0-9_])", line))
    private = [name for name in names if not registry[name].get("public")]
    groups = tuple(sorted({g for name in private for g in registry[name].get("groups") or ()}))
    secret = ", ".join(names) or None
    if private:
        return Assessment(finding, secret, groups, None)
    if FIXTURE_PATH.search(finding.path):
        return Assessment(finding, secret, groups, f"test fixture (`{finding.path}`)")
    if names:
        return Assessment(finding, secret, groups, f"`{secret}` registered `public = true` (shipped in clients by design)")
    return Assessment(finding, secret, groups, None)


def _fingerprint(assessments: list[Assessment]) -> str:
    keys = sorted(f"{a.finding.path}:{a.finding.line}:{a.finding.detector}" for a in assessments)
    return hashlib.sha256("\n".join(keys).encode()).hexdigest()[:16]


def issue_title(subject: Subject) -> str:
    where = f"PR {subject.ref}" if subject.kind == "pr" else f"branch `{subject.ref}`"
    return f"security: GitGuardian flagged a secret on {where}"


def issue_body(repo: str, subject: Subject, assessments: list[Assessment]) -> str:
    where = f"PR {subject.ref}" if subject.kind == "pr" else f"branch `{subject.ref}`"
    rows = [
        f"| `{a.finding.path}` | {a.finding.line or '?'} | {a.finding.detector} | `{a.finding.commit[:7]}` | "
        f"{f'`{a.secret}`' if a.secret else 'not registered'} | {a.dismiss or 'leak'} |"
        for a in assessments
    ]
    leaks = [a for a in assessments if not a.dismiss]
    groups = sorted({g for a in leaks for g in a.groups})
    lines = [
        f"GitGuardian flagged a secret on {where} at commit `{subject.sha[:7]}`. The check never blocks a merge "
        "(#635, `.github/check-classes.json`); this issue tracks the response. The secret's value is never copied here.",
        "",
        "| File | Line | Detector | Commit | Registered secret | Verdict |",
        "|---|---|---|---|---|---|",
        *rows,
        "",
    ]
    if leaks:
        lines += ["## Rotate", "", "A leak means rotation without waiting for approval (AGENTS.md, Secrets)."]
        if groups:
            lines += [
                f"Secret group(s): {', '.join(f'`{g}`' for g in groups)}.",
                "",
                "```sh",
                "scripts/secrets/rotate.py " + " ".join(f"--group {g}" for g in groups),
                "```",
            ]
        if any(not a.secret for a in leaks):
            lines += [
                "",
                "A flagged value is not registered in `scripts/secrets/registry.toml`: identify it, register it with "
                "the groups of the places it is stored, then rotate that group with "
                "`scripts/secrets/rotate.py --group <NAME>`.",
            ]
        lines.append("")
    checks = ", ".join(f"https://github.com/{repo}/runs/{i}" for i in subject.check_run_ids)
    lines += [
        f"Check run(s): {checks}",
        "",
        f"<!-- {MARKER}: {subject.key} -->",
        f"<!-- {FINGERPRINT}: {_fingerprint(assessments)} -->",
    ]
    return "\n".join(lines) + "\n"


def _existing(gh: Gh, repo: str) -> dict[str, dict[str, Any]]:
    out = gh(
        "api", "--paginate", f"repos/{repo}/issues?labels={quote(LABEL, safe='')}&state=all&per_page=100",
        "--jq", ".[] | {number, state, body}",
    )
    found: dict[str, dict[str, Any]] = {}
    for line in out.splitlines():
        if not line.strip():
            continue
        issue = json.loads(line)
        match = re.search(rf"<!-- {MARKER}: (\S+) -->", issue.get("body") or "")
        if match and match.group(1) not in found:
            found[match.group(1)] = issue
    return found


def _send(gh: Gh, method: str, endpoint: str, payload: dict[str, Any]) -> dict[str, Any]:
    return json.loads(gh("api", endpoint, "-X", method, "--input", "-", stdin=json.dumps(payload)) or "{}")


def follow_up(
    repo: str,
    subjects: list[Subject],
    gh: Gh,
    registry: dict[str, dict[str, Any]] | None = None,
) -> tuple[list[str], list[str]]:
    """Open, update, reopen or close one `risk/security` issue per subject.

    Returns (one note per action, one error per subject that failed); a failed subject
    never stops the others, and the caller fails its run on any error.
    """
    if not subjects:
        return [], []
    registry = load_registry() if registry is None else registry
    existing = _existing(gh, repo)
    notes: list[str] = []
    errors: list[str] = []
    for subject in subjects:
        try:
            notes += _follow_up_one(repo, subject, gh, registry, existing)
        except (RuntimeError, KeyError, TypeError, ValueError) as error:
            errors.append(f"{subject.ref}: {error}")
    return notes, errors


def _follow_up_one(
    repo: str,
    subject: Subject,
    gh: Gh,
    registry: dict[str, dict[str, Any]],
    existing: dict[str, dict[str, Any]],
) -> list[str]:
    notes: list[str] = []
    findings: list[Finding] = []
    for run_id in subject.check_run_ids:
        annotations = json.loads(gh("api", f"repos/{repo}/check-runs/{run_id}/annotations?per_page=100") or "[]")
        text = ""
        if not annotations:
            text = (json.loads(gh("api", f"repos/{repo}/check-runs/{run_id}")).get("output") or {}).get("text") or ""
        findings += parse_findings(annotations, text, subject.sha)
    if not findings:
        findings = [Finding("?", None, "unparsed GitGuardian finding", subject.sha)]
    assessments = [assess(f, _line(gh, repo, f), registry) for f in findings]
    body = issue_body(repo, subject, assessments)
    dismiss = all(a.dismiss for a in assessments)
    issue = existing.get(subject.key)
    if issue is None:
        number = int(_send(gh, "POST", f"repos/{repo}/issues", {
            "title": issue_title(subject), "body": body, "labels": [LABEL],
        })["number"])
        issue = {"number": number, "state": "open", "body": body}
        existing[subject.key] = issue
        notes.append(f"GitGuardian {subject.ref}: opened #{number}")
    number = int(issue["number"])
    if dismiss:
        if issue["state"] == "open" or issue.get("body") != body:
            reasons = "; ".join(sorted({a.dismiss or "" for a in assessments}))
            if issue.get("body") != body:
                _send(gh, "PATCH", f"repos/{repo}/issues/{number}", {"body": body})
            _send(gh, "POST", f"repos/{repo}/issues/{number}/comments",
                  {"body": f"Not a leak, closing: {reasons}."})
            _send(gh, "PATCH", f"repos/{repo}/issues/{number}", {"state": "closed", "state_reason": "not_planned"})
            notes.append(f"GitGuardian {subject.ref}: closed #{number} ({reasons})")
        return notes
    unchanged = f"<!-- {FINGERPRINT}: {_fingerprint(assessments)} -->" in (issue.get("body") or "")
    if issue["state"] != "open" and unchanged:
        return notes  # resolved by a human for these exact findings
    if issue.get("body") != body or issue["state"] != "open":
        _send(gh, "PATCH", f"repos/{repo}/issues/{number}", {"body": body, "state": "open"})
        notes.append(f"GitGuardian {subject.ref}: updated #{number}")
    return notes
