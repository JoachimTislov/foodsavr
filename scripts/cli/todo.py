#!/usr/bin/env python3
"""Ranked work queue for `./foodsavr todo` (#1197).

Prints what to work on next, following the AGENTS.md task order: open PRs
first, then open issues, then backlog. The bucket order (the "hierarchy") is
repo-decided, never hardcoded. Resolution precedence (first source that yields
a valid hierarchy wins; `policySource` in the output reports which one):

  1. `--hierarchy <csv>` CLI flag                          -> "cli"
  2. `TODO_HIERARCHY` environment variable                 -> "env"
  3. GitHub repository variable `TODO_HIERARCHY`, read with
     `gh variable get TODO_HIERARCHY` and persisted in the local cache
                                                            -> "repo-variable"
     (when gh is unavailable/offline: the cached value     -> "repo-variable-cache")
  4. repo-tracked policy file `.agents/todo-hierarchy` (csv), if present
                                                            -> "policy-file"
  5. default `prs,issues,backlog`, matching AGENTS.md      -> "default"

Buckets: `prs` (open pull requests), `issues` (open issues), `backlog`
(open issues with a backlog signal: a `backlog` label, a `Backlog: true` body
line, or a `priority/low` label without an active-triage label, i.e. no label
starting with `triage` and no `in-progress` label).

Intra-bucket ranking (lower sorts first):
  1. `Order: <integer>` body metadata line, ascending; items without it sort
     after every ordered item
  2. priority: `Priority: critical|high|medium|low` body line first, then the
     `priority/*` GitHub labels (critical < high < medium < low < unranked)
  3. non-draft PRs ahead of draft PRs
  4. blocked items (a `blocked` label or a `Blocked: true` body line) last
  5. item number ascending (deterministic tie-breaker)

Body metadata keys are case-insensitive `Key: value` lines embedded in the
issue/PR body.

Offline behavior: `--offline` (or `gh` missing, unauthenticated, or failing)
never crashes and always exits 0. GitHub items then come from the cache
`.agents/state/todo-cache.json` (gitignored; `source: "cache"`), or the command
degrades to a local-only git view (`source: "local-only"`: current branch,
worktrees, dirty state, local branches) when no cache exists. Local git
state is always included in the output.
"""

from __future__ import annotations

import json
import os
import re
import sys
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable, Iterable, Mapping

from common import capture_cmd

SCHEMA_VERSION = 1
HIERARCHY_ENV_VAR = "TODO_HIERARCHY"
REPO_VARIABLE = "TODO_HIERARCHY"
POLICY_FILE = ".agents/todo-hierarchy"
CACHE_FILE = ".agents/state/todo-cache.json"
DEFAULT_HIERARCHY: tuple[str, ...] = ("prs", "issues", "backlog")
BUCKETS: tuple[str, ...] = ("prs", "issues", "backlog")
PRIORITIES: tuple[str, ...] = ("critical", "high", "medium", "low")
PRIORITY_RANK = {name: idx for idx, name in enumerate(PRIORITIES)}
PRIORITY_LABEL_PREFIX = "priority/"
BACKLOG_LABEL = "backlog"
BLOCKED_LABEL = "blocked"
IN_PROGRESS_LABEL = "in-progress"
GH_LIMIT = 200

PR_JSON_FIELDS = "number,title,body,labels,url,isDraft,headRefName,updatedAt"
ISSUE_JSON_FIELDS = "number,title,body,labels,url,updatedAt"

_META_RE = re.compile(r"^\s*(?:[-*+]\s*)?(order|priority|backlog|blocked)\s*:\s*(.*?)\s*$", re.IGNORECASE)
_INT_RE = re.compile(r"^[+-]?\d+$")
_TRUTHY = {"true", "yes", "1", "on"}

TODO_HELP_EPILOG = f"""\
hierarchy (bucket order; repo-decided, first source that wins is reported as policy source):
  1. --hierarchy <csv>                 e.g. --hierarchy prs,issues,backlog
  2. {HIERARCHY_ENV_VAR} environment variable       e.g. {HIERARCHY_ENV_VAR}=issues,prs ./foodsavr todo
  3. GitHub repository variable {REPO_VARIABLE}    read via `gh variable get {REPO_VARIABLE}`,
     persisted in the local cache and reused when gh is unavailable
  4. repo-tracked policy file {POLICY_FILE} (csv), if present
  5. default: {",".join(DEFAULT_HIERARCHY)} (the AGENTS.md task order)
  Buckets: prs (open PRs), issues (open issues), backlog (open issues with a
  `backlog` label, a `Backlog: true` body line, or a `priority/low` label without
  active triage).

intra-bucket ranking (lower first):
  1. `Order: <integer>` body line, ascending (items without it sort last)
  2. `Priority: critical|high|medium|low` body line, else `priority/*` labels
  3. non-draft PRs ahead of drafts
  4. blocked items (`blocked` label or `Blocked: true`) last
  5. item number ascending (deterministic tie-breaker)
  Body metadata keys are case-insensitive `Key: value` lines.

output:
  --format table (default)   human-readable ranked table with policy/source header
  --format json               machine-readable: schemaVersion, generatedAt, source,
                              cachedAt, policy, localGit, items
  --format markdown           Markdown table, for issues/comments/prompts

offline / cache:
  --offline skips gh entirely. When gh is missing, unauthenticated, or fails, the
  command falls back automatically and still exits 0: cached GitHub items from
  {CACHE_FILE} (source: "cache"), or a local-only git view (source: "local-only":
  current branch, worktrees via `git worktree list`, dirty state, local branches)
  when no cache exists. {CACHE_FILE} lives under .agents/state/, which is gitignored,
  so the cache never dirties the working tree.
"""


# ---------------------------------------------------------------------------
# Model + parsing
# ---------------------------------------------------------------------------


@dataclass
class WorkItem:
    kind: str  # "pr" | "issue"
    number: int
    title: str
    body: str = ""
    labels: list[str] = field(default_factory=list)
    url: str = ""
    is_draft: bool = False
    order: int | None = None
    priority: str | None = None
    backlog: bool = False
    blocked: bool = False
    bucket: str = ""


def parse_body_metadata(body: str) -> dict[str, Any]:
    """Extract `Order:` / `Priority:` / `Backlog:` / `Blocked:` body lines (case-insensitive)."""
    meta: dict[str, Any] = {"order": None, "priority": None, "backlog": False, "blocked": False}
    for line in (body or "").splitlines():
        match = _META_RE.match(line)
        if not match:
            continue
        key = match.group(1).lower()
        value = match.group(2)
        if key == "order" and _INT_RE.match(value):
            meta["order"] = int(value)
        elif key == "priority" and value.lower() in PRIORITY_RANK:
            meta["priority"] = value.lower()
        elif key == "backlog":
            meta["backlog"] = value.lower() in _TRUTHY
        elif key == "blocked":
            meta["blocked"] = value.lower() in _TRUTHY
    return meta


def label_names(labels: Iterable[Any] | None) -> list[str]:
    """Normalize gh --json labels (list of {name: ...} objects) to plain strings."""
    names: list[str] = []
    for label in labels or []:
        name = label.get("name") if isinstance(label, Mapping) else label
        if isinstance(name, str) and name:
            names.append(name)
    return names


def label_priority(labels: Iterable[str]) -> str | None:
    for label in labels:
        low = label.lower()
        if low.startswith(PRIORITY_LABEL_PREFIX):
            value = low[len(PRIORITY_LABEL_PREFIX):]
            if value in PRIORITY_RANK:
                return value
    return None


def item_from_gh(kind: str, raw: Mapping[str, Any]) -> WorkItem:
    labels = label_names(raw.get("labels"))
    meta = parse_body_metadata(str(raw.get("body") or ""))
    low_labels = {label.lower() for label in labels}
    return WorkItem(
        kind=kind,
        number=int(raw.get("number") or 0),
        title=str(raw.get("title") or ""),
        body=str(raw.get("body") or ""),
        labels=labels,
        url=str(raw.get("url") or ""),
        is_draft=bool(raw.get("isDraft")) if kind == "pr" else False,
        order=meta["order"],
        priority=meta["priority"] or label_priority(labels),
        backlog=meta["backlog"],
        blocked=meta["blocked"] or BLOCKED_LABEL in low_labels,
    )


# ---------------------------------------------------------------------------
# Classification + ranking
# ---------------------------------------------------------------------------


def is_backlog_item(item: WorkItem) -> bool:
    """Backlog signal: `backlog` label, `Backlog: true` body line, or `priority/low`
    without active triage (no `triage*` and no `in-progress` label)."""
    low_labels = {label.lower() for label in item.labels}
    if item.backlog or BACKLOG_LABEL in low_labels:
        return True
    if label_priority(item.labels) == "low" and not any(
        label.startswith("triage") or label == IN_PROGRESS_LABEL for label in low_labels
    ):
        return True
    return False


def classify(item: WorkItem) -> str:
    if item.kind == "pr":
        return "prs"
    return "backlog" if is_backlog_item(item) else "issues"


def sort_key(item: WorkItem) -> tuple[Any, ...]:
    """Intra-bucket ranking; see the module docstring for the documented order."""
    order_key = item.order if item.order is not None else float("inf")
    priority_key = PRIORITY_RANK.get(item.priority or "", len(PRIORITIES))
    return (order_key, priority_key, 1 if item.is_draft else 0, 1 if item.blocked else 0, item.number)


def rank_items(items: list[WorkItem], hierarchy: tuple[str, ...]) -> list[WorkItem]:
    bucket_index = {name: idx for idx, name in enumerate(hierarchy)}
    return sorted(
        items,
        key=lambda it: (bucket_index.get(it.bucket, len(hierarchy)), *sort_key(it)),
    )


# ---------------------------------------------------------------------------
# Hierarchy resolution (repo-decided, never hardcoded)
# ---------------------------------------------------------------------------


def parse_hierarchy(raw: str) -> tuple[str, ...]:
    buckets: list[str] = []
    for token in (raw or "").split(","):
        name = token.strip().lower()
        if not name:
            continue
        if name not in BUCKETS:
            raise ValueError(
                f"unknown bucket {name!r} in hierarchy {raw!r} (supported: {', '.join(BUCKETS)})"
            )
        if name not in buckets:
            buckets.append(name)
    if not buckets:
        raise ValueError(f"empty hierarchy {raw!r} (supported buckets: {', '.join(BUCKETS)})")
    return tuple(buckets)


def resolve_hierarchy(
    root: Path,
    cli_value: str | None = None,
    *,
    env: Mapping[str, str] | None = None,
    offline: bool = False,
    cache: dict[str, Any] | None = None,
    gh_lookup: Callable[[Path], str | None] | None = None,
) -> tuple[tuple[str, ...], str]:
    """Resolve the bucket hierarchy and report which source decided it."""
    env = os.environ if env is None else env
    if gh_lookup is None:
        gh_lookup = fetch_repo_variable

    def attempt(raw: str, source: str) -> tuple[tuple[str, ...], str] | None:
        try:
            return parse_hierarchy(raw), source
        except ValueError as exc:
            print(f"warning: ignoring {source}: {exc}", file=sys.stderr)
            return None

    if cli_value:
        # The explicit flag is strict: an invalid value is a usage error (exit 2).
        return parse_hierarchy(cli_value), "cli"

    raw = (env.get(HIERARCHY_ENV_VAR) or "").strip()
    if raw:
        hit = attempt(raw, f"${HIERARCHY_ENV_VAR} (env)")
        if hit:
            return hit[0], "env"

    if not offline:
        raw = gh_lookup(root)
        if raw and raw.strip():
            hit = attempt(raw, f"repository variable {REPO_VARIABLE}")
            if hit:
                return hit[0], "repo-variable"

    cached_var = str((cache or {}).get("hierarchyVariable") or "").strip()
    if cached_var:
        hit = attempt(cached_var, f"cached repository variable {REPO_VARIABLE}")
        if hit:
            return hit[0], "repo-variable-cache"

    policy_path = root / POLICY_FILE
    if policy_path.is_file():
        hit = attempt(policy_path.read_text(encoding="utf-8"), f"policy file {POLICY_FILE}")
        if hit:
            return hit[0], "policy-file"

    return DEFAULT_HIERARCHY, "default"


# ---------------------------------------------------------------------------
# gh access + cache (all subprocess calls go through capture_cmd)
# ---------------------------------------------------------------------------


def _gh_json(root: Path, argv: list[str], timeout: int = 30) -> Any | None:
    proc = capture_cmd(["gh", *argv], root=root, timeout=timeout)
    if proc.returncode != 0 or not proc.stdout.strip():
        return None
    try:
        return json.loads(proc.stdout)
    except ValueError:
        return None


def fetch_repo_variable(root: Path) -> str | None:
    """Read the TODO_HIERARCHY repository variable; None when gh is unusable or it is unset."""
    proc = capture_cmd(["gh", "variable", "get", REPO_VARIABLE], root=root, timeout=20)
    if proc.returncode == 0 and proc.stdout.strip():
        return proc.stdout.strip()
    return None


def fetch_github_items(root: Path) -> dict[str, list[dict[str, Any]]] | None:
    """Fetch open PRs and issues via gh; None when gh is missing/unauthenticated/failing."""
    prs = _gh_json(root, ["pr", "list", "--state", "open", "--limit", str(GH_LIMIT), "--json", PR_JSON_FIELDS])
    issues = _gh_json(root, ["issue", "list", "--state", "open", "--limit", str(GH_LIMIT), "--json", ISSUE_JSON_FIELDS])
    if prs is None and issues is None:
        return None
    return {"prs": prs or [], "issues": issues or []}


def cache_path(root: Path) -> Path:
    return root / CACHE_FILE


def load_cache(root: Path) -> dict[str, Any] | None:
    path = cache_path(root)
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def save_cache(root: Path, data: dict[str, Any]) -> None:
    """Best-effort cache write; never fails the command. .agents/state/ is gitignored."""
    path = cache_path(root)
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    except OSError:
        pass


def collect_local_git(root: Path) -> dict[str, Any]:
    """Local git state: current branch, HEAD, dirty state, worktrees, local branches."""
    branch_proc = capture_cmd(["git", "rev-parse", "--abbrev-ref", "HEAD"], root=root)
    head_proc = capture_cmd(["git", "rev-parse", "--short", "HEAD"], root=root)
    status_proc = capture_cmd(["git", "status", "--porcelain"], root=root)
    changed = [line for line in status_proc.stdout.splitlines() if line.strip()] if status_proc.returncode == 0 else []

    worktrees: list[dict[str, str]] = []
    wt_proc = capture_cmd(["git", "worktree", "list", "--porcelain"], root=root)
    if wt_proc.returncode == 0:
        current: dict[str, str] | None = None
        for line in wt_proc.stdout.splitlines():
            if line.startswith("worktree "):
                if current is not None:
                    worktrees.append(current)
                current = {"path": line[len("worktree "):]}
            elif current is not None and line.startswith("branch "):
                current["branch"] = line[len("branch "):].replace("refs/heads/", "")
            elif current is not None and line.startswith("HEAD "):
                current["head"] = line[len("HEAD "):]
        if current is not None:
            worktrees.append(current)

    branch_list_proc = capture_cmd(["git", "branch", "--format=%(refname:short)"], root=root)
    branches = (
        [line.strip() for line in branch_list_proc.stdout.splitlines() if line.strip()]
        if branch_list_proc.returncode == 0 else []
    )
    remote_proc = capture_cmd(["git", "remote", "get-url", "origin"], root=root)
    return {
        "branch": branch_proc.stdout.strip() if branch_proc.returncode == 0 and branch_proc.stdout.strip() else "HEAD",
        "head": head_proc.stdout.strip() if head_proc.returncode == 0 else "",
        "dirty": bool(changed),
        "changedFiles": changed,
        "worktrees": worktrees,
        "localBranches": branches,
        "origin": remote_proc.stdout.strip() if remote_proc.returncode == 0 else "",
    }


# ---------------------------------------------------------------------------
# Report assembly
# ---------------------------------------------------------------------------


def _has_cached_items(cache: dict[str, Any] | None) -> bool:
    return bool(cache) and ("prs" in cache or "issues" in cache)


def build_report(
    root: Path,
    *,
    hierarchy_flag: str | None = None,
    offline: bool = False,
    env: Mapping[str, str] | None = None,
) -> dict[str, Any]:
    """Assemble the todo payload; never raises on gh failure (graceful fallback)."""
    cache = load_cache(root)
    generated_at = datetime.now(timezone.utc).isoformat(timespec="seconds")

    source = "live"
    cached_at: str | None = None
    raw_prs: list[dict[str, Any]] = []
    raw_issues: list[dict[str, Any]] = []
    variable: str | None = None

    if not offline:
        fetched = fetch_github_items(root)
        if fetched is not None:
            raw_prs = fetched["prs"]
            raw_issues = fetched["issues"]
            variable = fetch_repo_variable(root)
            save_cache(root, {
                "cachedAt": generated_at,
                "hierarchyVariable": variable,
                "prs": raw_prs,
                "issues": raw_issues,
            })
        else:
            offline = True  # gh missing / unauthenticated / failed: graceful fallback

    if offline:
        if _has_cached_items(cache):
            source = "cache"
            cached_at = str(cache.get("cachedAt") or "")
            raw_prs = list(cache.get("prs") or [])
            raw_issues = list(cache.get("issues") or [])
        else:
            source = "local-only"

    hierarchy, policy_source = resolve_hierarchy(
        root,
        hierarchy_flag,
        env=env,
        offline=offline,
        cache=cache,
        gh_lookup=lambda _root: variable,
    )

    items = [item_from_gh("pr", raw) for raw in raw_prs]
    items += [item_from_gh("issue", raw) for raw in raw_issues]
    for item in items:
        item.bucket = classify(item)
    ranked = rank_items(items, hierarchy)

    payload_items = [
        {
            "rank": rank,
            "bucket": item.bucket,
            "kind": item.kind,
            "ref": f"#{item.number}",
            "number": item.number,
            "title": item.title,
            "url": item.url,
            "priority": item.priority,
            "order": item.order,
            "draft": item.is_draft,
            "blocked": item.blocked,
            "labels": item.labels,
        }
        for rank, item in enumerate(ranked, 1)
    ]

    return {
        "schemaVersion": SCHEMA_VERSION,
        "generatedAt": generated_at,
        "source": source,
        "cachedAt": cached_at,
        "policy": {
            "hierarchy": list(hierarchy),
            "raw": ",".join(hierarchy),
            "source": policy_source,
        },
        "localGit": collect_local_git(root),
        "items": payload_items,
    }


# ---------------------------------------------------------------------------
# Rendering
# ---------------------------------------------------------------------------


def _git_summary_line(payload: dict[str, Any]) -> str:
    git = payload["localGit"]
    parts = [f"branch {git.get('branch')} @ {git.get('head') or '?'}"]
    if git.get("origin"):
        parts.append(f"origin {git['origin']}")
    parts.append("dirty" if git.get("dirty") else "clean")
    parts.append(f"{len(git.get('worktrees') or [])} worktree(s)")
    parts.append(f"{len(git.get('localBranches') or [])} local branch(es)")
    return "Git: " + ", ".join(parts)


def _source_line(payload: dict[str, Any]) -> str:
    line = f"Source: {payload['source']}"
    if payload.get("cachedAt"):
        line += f" (cached at {payload['cachedAt']})"
    return line


def render_table(payload: dict[str, Any]) -> str:
    pol = payload["policy"]
    lines = [
        "FoodSavr todo - what to work on next",
        f"Policy: {pol['raw']} (source: {pol['source']})",
        _source_line(payload),
        _git_summary_line(payload),
        "",
    ]
    items = payload["items"]
    if not items:
        git = payload["localGit"]
        lines.append("No GitHub items available (gh unavailable or --offline without cache); local git state only.")
        lines.append(f"  branch: {git.get('branch')}")
        for wt in git.get("worktrees") or []:
            lines.append(f"  worktree: {wt.get('path')} ({wt.get('branch', '?')})")
        return "\n".join(lines) + "\n"

    header = ("Rank", "Bucket", "Ref", "Priority", "Order", "Flags", "Title")
    rows = [
        (
            str(it["rank"]),
            it["bucket"],
            it["ref"],
            it["priority"] or "-",
            str(it["order"]) if it["order"] is not None else "-",
            ",".join(name for name, on in (("draft", it["draft"]), ("blocked", it["blocked"])) if on) or "-",
            it["title"],
        )
        for it in items
    ]
    cols = len(header)
    widths = [max(len(r[i]) for r in [header, *rows]) for i in range(cols - 1)]

    def fmt(row: tuple[str, ...]) -> str:
        cells = [row[i].ljust(widths[i]) for i in range(cols - 1)]
        cells.append(row[cols - 1])
        return "  ".join(cells).rstrip()

    lines.append(fmt(header))
    lines.append("  ".join("-" * w for w in widths) + "  -----")
    lines.extend(fmt(row) for row in rows)
    return "\n".join(lines) + "\n"


def render_json(payload: dict[str, Any]) -> str:
    return json.dumps(payload, indent=2) + "\n"


def render_markdown(payload: dict[str, Any]) -> str:
    pol = payload["policy"]
    git = payload["localGit"]
    source_line = _source_line(payload)
    lines = [
        "# FoodSavr todo",
        "",
        f"- Policy: `{pol['raw']}` (source: `{pol['source']}`)",
        f"- {source_line}",
        f"- {_git_summary_line(payload)}",
        "",
    ]
    items = payload["items"]
    if not items:
        lines.append("_No GitHub items available (gh unavailable or --offline without cache); local git state only._")
        lines.append("")
        lines.append(f"- Current branch: `{git.get('branch')}`")
        for wt in git.get("worktrees") or []:
            lines.append(f"- Worktree: `{wt.get('path')}` (`{wt.get('branch', '?')}`)")
        return "\n".join(lines) + "\n"

    lines.append("| Rank | Bucket | Ref | Priority | Order | Flags | Title |")
    lines.append("| ---: | :--- | :--- | :--- | ---: | :--- | :--- |")
    for it in items:
        ref = f"[#{it['number']}]({it['url']})" if it["url"] else f"#{it['number']}"
        flags = ", ".join(name for name, on in (("draft", it["draft"]), ("blocked", it["blocked"])) if on) or "-"
        title = it["title"].replace("|", "\\|")
        order = str(it["order"]) if it["order"] is not None else "-"
        lines.append(f"| {it['rank']} | {it['bucket']} | {ref} | {it['priority'] or '-'} | {order} | {flags} | {title} |")
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------------------
# Handler
# ---------------------------------------------------------------------------


def handle_todo(args: Any, root: Path) -> int:
    """`./foodsavr todo` entrypoint. Always exits 0 on gh failure (graceful fallback)."""
    fmt = getattr(args, "format", None) or "table"
    offline = bool(getattr(args, "offline", False))
    hierarchy_flag = getattr(args, "hierarchy", None)
    try:
        payload = build_report(root, hierarchy_flag=hierarchy_flag, offline=offline)
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    if fmt == "json":
        out = render_json(payload)
    elif fmt == "markdown":
        out = render_markdown(payload)
    else:
        out = render_table(payload)
    sys.stdout.write(out)
    return 0
