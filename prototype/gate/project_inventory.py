#!/usr/bin/env python3
"""PROTOTYPE: print the inventory declarative surface from live files."""

from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
API = ROOT / "lib/domains/inventory/api.dart"
REGISTRY = ROOT / "specs/registries/domains.yaml"
COMMAND = ROOT / "lib/contracts/stock_command.dart"


def inventory_registry_block(text: str) -> list[str]:
    lines = text.splitlines()
    start = next(i for i, line in enumerate(lines) if line.strip() == "- id: inventory")
    block = [lines[start]]
    for line in lines[start + 1 :]:
        if line.startswith("  - id:"):
            break
        block.append(line)
    return block


def class_fields(source: str, class_name: str) -> list[str]:
    match = re.search(
        rf"(?:final )?class {class_name} \{{(.*?)^\}}",
        source,
        re.S | re.M,
    )
    if not match:
        return []
    return re.findall(r"^\s+final .+\s(\w+);", match.group(1), re.M)


def class_methods(source: str, class_name: str) -> list[str]:
    match = re.search(
        rf"abstract class {class_name} \{{(.*?)^\}}",
        source,
        re.S | re.M,
    )
    if not match:
        return []
    methods = []
    for raw in re.findall(
        r"^\s+(?:Future<[^>]+>|Future<[^<]+<[^>]+>>)\s+(\w+)\(",
        match.group(1),
        re.M,
    ):
        methods.append(raw)
    return methods


def command_types(source: str) -> list[str]:
    return re.findall(r"'(\w+)' => \w+Command\(", source)


def main() -> None:
    api = API.read_text()
    print("IR inventory")
    for line in inventory_registry_block(REGISTRY.read_text()):
        stripped = line.strip()
        if stripped:
            print(f"  {stripped}")
    print("  type InventoryEntry")
    for field in class_fields(api, "InventoryEntry"):
        print(f"    field {field}")
    print("  api InventoryApi")
    for method in class_methods(api, "InventoryApi"):
        print(f"    op {method}")
    print("  api InventoryEntryApi")
    for method in class_methods(api, "InventoryEntryApi"):
        print(f"    op {method}")
    print("  command StockCommand")
    for kind in command_types(COMMAND.read_text()):
        print(f"    case {kind}")


if __name__ == "__main__":
    main()
