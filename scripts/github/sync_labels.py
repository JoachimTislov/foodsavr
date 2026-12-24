#!/usr/bin/env python3
"""Synchronize declarative, namespaced GitHub labels for an issue or PR."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
from pathlib import Path
from typing import Any
from urllib.parse import quote


ROOT = Path(__file__).resolve().parents[2]
CONFIG = ROOT / ".agents/github/labels.json"
_REPOSITORY_LABELS: dict[str, set[str]] = {}


def gh_json(repo: str, endpoint: str) -> Any:
    result = subprocess.run(
        ["gh", "api", f"repos/{repo}/{endpoint}"],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=True,
    )
    return json.loads(result.stdout)


def repo_name(value: str | None) -> str:
    if value:
        return value
    if os.environ.get("GH_REPO"):
        return os.environ["GH_REPO"]
    result = subprocess.run(["gh", "repo", "view", "--json", "nameWithOwner", "-q", ".nameWithOwner"], cwd=ROOT, capture_output=True, text=True, check=True)
    return result.stdout.strip()


def item_and_context(repo: str, number: int) -> tuple[dict[str, Any], list[str], list[dict[str, Any]]]:
    issue = gh_json(repo, f"issues/{number}")
    is_pr = "pull_request" in issue
    item = issue
    files: list[str] = []
    reviews: list[dict[str, Any]] = []
    if is_pr:
        pull = gh_json(repo, f"pulls/{number}")
        item = {**issue, **pull, "is_pull_request": True}
        files = [file["filename"] for file in gh_json(repo, f"pulls/{number}/files?per_page=100")]
        reviews = gh_json(repo, f"pulls/{number}/reviews?per_page=100")
    else:
        item["is_pull_request"] = False
    return item, files, reviews


def matches(text: str, patterns: list[str]) -> bool:
    return any(re.search(pattern, text, re.IGNORECASE) for pattern in patterns)


def classify(item: dict[str, Any], files: list[str], reviews: list[dict[str, Any]], config: dict[str, Any]) -> set[str]:
    text = f"{item.get('title', '')}\n{item.get('body', '')}"
    labels: set[str] = set()
    legacy_map = config.get("legacy_label_map", {})
    configured_labels = {label["name"] for label in config.get("labels", [])}
    existing_labels = {label["name"] for label in item.get("labels", [])}
    existing_types = {label for label in existing_labels & configured_labels if label.startswith("type/")}
    if not item.get("is_pull_request") and existing_types:
        # Preserve explicitly curated type/* labels on issues so edits do not overwrite triage.
        labels.update(existing_types)
    else:
        type_label = next((legacy_map[label] for label in existing_labels if label in legacy_map and legacy_map[label] and legacy_map[label].startswith("type/")), None)
        type_rules = config.get("title_body_rules", [])
        type_label = type_label or next((rule["label"] for rule in type_rules if matches(item.get("title", ""), rule["patterns"])), None)
        type_label = type_label or "type/task"
        labels.add(type_label)
    # Agent event logs and the frozen legacy logs ride along with every PR; they say nothing about its area.
    files = [path for path in files if not path.startswith(tuple(config.get("ignored_paths", [])))]
    area_matches = {
        rule["label"] for rule in config.get("path_rules", [])
        if any(matches(path, rule["patterns"]) for path in files)
    }
    for legacy in existing_labels:
        mapped = legacy_map.get(legacy)
        if mapped and mapped.startswith("area/"):
            area_matches.add(mapped)
    if area_matches:
        for label in config.get("area_priority", []):
            if label in area_matches:
                labels.add(label)
                break
    for rule in config.get("risk_rules", []):
        if any(matches(path, rule["patterns"]) for path in files):
            labels.add(rule["label"])
    # Risk and priority labels are human-curated (risk only ratchets up): a
    # manually added risk/* label keeps a PR on the owner-merge path even when
    # no changed path matches a risk rule.
    labels.update(label for label in existing_labels & configured_labels if label.startswith("risk/"))
    labels.update(label for label in existing_labels & configured_labels if label.startswith("priority/"))
    # domain/* is multi-valued: a pull request touching two domains carries
    # both labels. Issues have no changed files, so an explicitly applied
    # domain/* label is curated and is preserved like type/* and area/*.
    if item.get("is_pull_request"):
        for rule in config.get("domain_rules", []):
            if any(path.startswith(tuple(rule["paths"])) for path in files):
                labels.add(rule["label"])
    else:
        labels.update(label for label in existing_labels & configured_labels if label.startswith("domain/"))
    if not item.get("is_pull_request"):
        labels.update(label for label in existing_labels & configured_labels if label.startswith("area/"))
    # channel/* is prefilled on Widgetbook feedback issues and stays curated.
    labels.update(label for label in existing_labels & configured_labels if label.startswith("channel/"))
    return labels


def is_managed(name: str, prefixes: list[str]) -> bool:
    return any(name.startswith(prefix) for prefix in prefixes)


def stale_labels(current: set[str], config: dict[str, Any]) -> set[str]:
    legacy = set(config.get("legacy_label_map", {}))
    return {label for label in current if is_managed(label, config.get("managed_prefixes", [])) or label in legacy}


def ensure_labels(repo: str, desired: list[str], config: dict[str, Any]) -> None:
    if repo not in _REPOSITORY_LABELS:
        result = subprocess.run(
            ["gh", "api", f"repos/{repo}/labels?per_page=100", "--paginate", "--slurp"],
            cwd=ROOT, capture_output=True, text=True, check=True,
        )
        _REPOSITORY_LABELS[repo] = {
            label["name"] for page in json.loads(result.stdout) for label in page
        }
    existing = _REPOSITORY_LABELS[repo]
    for label in config.get("labels", []):
        name = label["name"]
        # Create every configured label, not only those on this item, so
        # Widgetbook issue-form prefills can apply channel/* immediately.
        if name not in existing:
            result = subprocess.run(
                ["gh", "api", f"repos/{repo}/labels", "-X", "POST", "-f", f"name={name}",
                 "-f", f"color={label['color']}", "-f", f"description={label['description']}"],
                cwd=ROOT, capture_output=True, text=True,
            )
            # Concurrent runs can create the same label. The issue update
            # verifies that the desired labels are available.
            if result.returncode == 0:
                existing.add(name)


def apply_labels(repo: str, number: int, current: set[str], desired: set[str], config: dict[str, Any]) -> dict[str, list[str]]:
    ensure_labels(repo, sorted(desired), config)
    add = sorted(desired - current)
    remove = sorted(stale_labels(current, config) - desired)
    # Write only the difference. Replacing the whole set from the snapshot read
    # earlier would drop labels added meanwhile, such as a concurrent door/one-way.
    if add:
        subprocess.run(
            ["gh", "api", f"repos/{repo}/issues/{number}/labels", "-X", "POST", "--input", "-"],
            input=json.dumps({"labels": add}), text=True, cwd=ROOT, capture_output=True, check=True,
        )
    for label in remove:
        result = subprocess.run(
            ["gh", "api", f"repos/{repo}/issues/{number}/labels/{quote(label, safe='')}", "-X", "DELETE"],
            text=True, cwd=ROOT, capture_output=True, check=False,
        )
        # A label already removed by someone else is fine; anything else is a real failure.
        if result.returncode and "404" not in (result.stderr or ""):
            raise subprocess.CalledProcessError(result.returncode, result.args, result.stdout, result.stderr)
    return {"added": add, "removed": remove}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo")
    parser.add_argument("--number", type=int)
    parser.add_argument("--all-open", action="store_true", help="sync every currently open issue and pull request")
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args(argv)
    config = json.loads(CONFIG.read_text(encoding="utf-8"))
    repo = repo_name(args.repo)
    if args.all_open:
        if args.number:
            parser.error("--all-open cannot be combined with --number")
        results = []
        for item in gh_json(repo, "issues?state=open&per_page=100"):
            number = item["number"]
            current_item, files, reviews = item_and_context(repo, number)
            current = {label["name"] for label in current_item.get("labels", [])}
            desired = classify(current_item, files, reviews, config)
            changes = apply_labels(repo, number, current, desired, config) if args.apply else {"added": sorted(desired - current), "removed": sorted(stale_labels(current, config) - desired)}
            results.append({"number": number, "desired": sorted(desired), "changes": changes})
        print(json.dumps({"repo": repo, "count": len(results), "applied": args.apply, "items": results}, indent=2, sort_keys=True))
        return 0
    if args.number is None:
        parser.error("either --number or --all-open is required")
    item, files, reviews = item_and_context(repo, args.number)
    current = {label["name"] for label in item.get("labels", [])}
    desired = classify(item, files, reviews, config)
    changes = apply_labels(repo, item["number"], current, desired, config) if args.apply else {
        "added": sorted(desired - current),
        "removed": sorted(stale_labels(current, config) - desired),
    }
    print(json.dumps({"repo": repo, "number": item["number"], "desired": sorted(desired), "changes": changes, "applied": args.apply}, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
