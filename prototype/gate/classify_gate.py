#!/usr/bin/env python3
"""PROTOTYPE: report-only classifier. Does not merge or fail CI."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DOMAIN_IDS = (
    "intake",
    "catalog",
    "catalogue",
    "inventory",
    "shopping_lists",
    "history",
    "suggestions",
    "insights",
)
IR_PREFIXES = (
    "specs/schemas/",
    "specs/registries/",
    "specs/contracts/",
    "lib/contracts/",
    "firestore.rules",
    "firestore-rules/",
)
TEST_PREFIXES = ("test/", "integration_test/")
CHURN_LOC = 80
CHURN_FILES = 3


def gh_json(args: list[str]) -> object:
    env = os.environ.copy()
    env.update({"NO_COLOR": "1", "GH_FORCE_TTY": "0", "CLICOLOR": "0"})
    out = subprocess.check_output(
        ["gh", *args],
        cwd=ROOT,
        env=env,
        text=True,
    )
    return json.loads(out)


def is_test(path: str) -> bool:
    name = path.rsplit("/", 1)[-1]
    return (
        path.startswith(TEST_PREFIXES)
        or name.endswith("_test.dart")
        or name.endswith("_test.py")
        or name.startswith("test_")
        and name.endswith(".py")
    )


def is_ir(path: str) -> bool:
    if path in IR_PREFIXES or path.startswith(IR_PREFIXES):
        return True
    return bool(re.fullmatch(r"lib/domains/[^/]+/api\.dart", path))


def domain_of(path: str) -> str | None:
    match = re.match(r"lib/domains/([^/]+)/", path)
    if match:
        return match.group(1)
    match = re.match(r"test/domains/([^/]+)/", path)
    if match:
        return match.group(1)
    return None


def is_modeled_internal(path: str, modeled: set[str]) -> bool:
    domain = domain_of(path)
    if domain is None or domain not in modeled:
        return False
    if path.endswith("/api.dart"):
        return False
    return (
        f"/src/" in f"/{path}"
        or path.endswith("/testing.dart")
        or path.startswith("test/domains/")
    )


def classify(files: list[dict], modeled: set[str]) -> dict:
    paths = [item["path"] for item in files]
    ir = [path for path in paths if is_ir(path)]
    unmodeled = [
        path
        for path in paths
        if not is_ir(path) and not is_modeled_internal(path, modeled)
    ]
    non_test = [item for item in files if not is_test(item["path"])]
    tests = [item["path"] for item in files if is_test(item["path"])]
    loc = sum(item.get("additions", 0) + item.get("deletions", 0) for item in non_test)
    reasons: list[str] = []
    if ir:
        reasons.append("delta_ir:" + ",".join(ir))
    if unmodeled:
        reasons.append("unmodeled:" + ",".join(unmodeled))
    if loc > CHURN_LOC:
        reasons.append(f"budget_loc:{loc}>{CHURN_LOC}")
    if len(non_test) > CHURN_FILES:
        reasons.append(f"budget_files:{len(non_test)}>{CHURN_FILES}")
    if not tests:
        reasons.append("no_test_change")
    verdict = "AUTO_BUGFIX" if not reasons else "HUMAN_REQUIRED"
    return {
        "verdict": verdict,
        "modeled": sorted(modeled),
        "delta_ir": ir,
        "unmodeled": unmodeled,
        "non_test_files": [item["path"] for item in non_test],
        "non_test_loc": loc,
        "tests": tests,
        "reasons": reasons,
        "path_b": "HUMAN_REQUIRED:no_signed_ir",
    }


def load_pr(number: int) -> dict:
    data = gh_json(
        [
            "pr",
            "view",
            str(number),
            "--repo",
            "JoachimTislov/foodsavr",
            "--json",
            "number,title,files,labels",
        ]
    )
    assert isinstance(data, dict)
    return data


def merged_numbers(limit: int) -> list[int]:
    data = gh_json(
        [
            "pr",
            "list",
            "--repo",
            "JoachimTislov/foodsavr",
            "--state",
            "merged",
            "--limit",
            str(limit),
            "--json",
            "number",
        ]
    )
    assert isinstance(data, list)
    return [int(item["number"]) for item in data]


def modeled_sets() -> dict[str, set[str]]:
    return {
        "inventory": {"inventory"},
        "domains": set(DOMAIN_IDS),
    }


def print_result(pr: dict, results: dict[str, dict]) -> None:
    print(f"#{pr['number']} {pr['title']}")
    for name, result in results.items():
        print(f"  {name}: {result['verdict']}")
        for reason in result["reasons"]:
            print(f"    {reason}")
        print(f"    path_b {result['path_b']}")
        print(
            f"    churn files={len(result['non_test_files'])} loc={result['non_test_loc']} tests={len(result['tests'])}"
        )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--pr", type=int)
    parser.add_argument("--merged", type=int)
    args = parser.parse_args()
    if not args.pr and not args.merged:
        parser.error("pass --pr N or --merged N")

    numbers = [args.pr] if args.pr else merged_numbers(args.merged)
    tallies = {name: {"AUTO_BUGFIX": 0, "HUMAN_REQUIRED": 0} for name in modeled_sets()}
    for number in numbers:
        pr = load_pr(number)
        results = {
            name: classify(pr["files"], modeled)
            for name, modeled in modeled_sets().items()
        }
        print_result(pr, results)
        for name, result in results.items():
            tallies[name][result["verdict"]] += 1
        print()
    print("TALLY")
    for name, counts in tallies.items():
        print(
            f"  {name}: AUTO_BUGFIX={counts['AUTO_BUGFIX']} HUMAN_REQUIRED={counts['HUMAN_REQUIRED']}"
        )
    print("  path_b: AUTO_PREAGREED=0 (no signed IR on develop)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
