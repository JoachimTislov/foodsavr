#!/usr/bin/env python3
"""`./foodsavr work linkmap` — manage the FoodSavr data-source semantic link map.

The map lives in tool/linkmap/linkmap.json. Read-only subcommands (list,
show, links, validate) always run. Mutating subcommands (add-source,
add-link, remove) default to dry-run and require --apply/--yes, per the
CLI's global safety convention.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

DEFAULT_MAP = Path("tool/linkmap/linkmap.json")

USAGE = (
    "Usage: ./foodsavr work linkmap "
    "<list|show|links|validate|add-source|add-link|remove> [options]"
)


def _load_map(root: Path, map_path: Path | None) -> dict[str, Any]:
    path = (root / map_path) if map_path else (root / DEFAULT_MAP)
    if not path.is_file():
        print(f"linkmap not found: {path.relative_to(root)}", file=sys.stderr)
        raise SystemExit(66)
    return json.loads(path.read_text(encoding="utf-8"))


def _save_map(root: Path, map_path: Path | None, data: dict[str, Any]) -> None:
    path = (root / map_path) if map_path else (root / DEFAULT_MAP)
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def _sources(data: dict[str, Any]) -> list[dict[str, Any]]:
    return data["sources"]


def _links(data: dict[str, Any]) -> list[dict[str, Any]]:
    return data["links"]


def _cmd_list(data: dict[str, Any]) -> int:
    print("SOURCES")
    for s in _sources(data):
        extra = s.get("license") or s.get("services") or ""
        print(f"  {s['id']}\t{s['kind']}\t{extra}")
    print("LINKS")
    for link in _links(data):
        print(f"  {link['id']}\t{link['from']} -> {link['to']} via {link['via']}")
    return 0


def _cmd_show(data: dict[str, Any], item_id: str | None) -> int:
    if not item_id:
        print("show requires an id", file=sys.stderr)
        return 64
    for entry in [*_sources(data), *_links(data)]:
        if entry["id"] == item_id:
            print(json.dumps(entry, indent=2))
            return 0
    print(f"not found: {item_id}", file=sys.stderr)
    return 66


def _cmd_links(data: dict[str, Any], source_id: str | None) -> int:
    for link in _links(data):
        if source_id is None or source_id in (link["from"], link["to"]):
            print(f"{link['id']}\t{link['from']} -> {link['to']} via {link['via']}")
            if link.get("semantics"):
                print(f"  {link['semantics']}")
    return 0


def _cmd_validate(data: dict[str, Any]) -> int:
    ids = {s["id"] for s in _sources(data)}
    errors = 0
    for link in _links(data):
        for end in (link["from"], link["to"]):
            if end.split(".")[0] not in ids:
                print(f"link {link['id']} references unknown source: {end}", file=sys.stderr)
                errors += 1
    if errors:
        return 65
    print(f"ok: {len(ids)} sources, {len(_links(data))} links")
    return 0


def _apply_flag(args: Any) -> bool:
    return bool(getattr(args, "apply", False) or getattr(args, "yes", False)) and not getattr(
        args, "dry_run", False
    )


def _cmd_add_source(args: Any, root: Path, data: dict[str, Any]) -> int:
    if any(s["id"] == args.id for s in _sources(data)):
        print(f"source already exists: {args.id}", file=sys.stderr)
        return 65
    entry = {"id": args.id, "kind": args.kind}
    for pair in args.fields or []:
        if "=" not in pair:
            print(f"field must be key=value: {pair}", file=sys.stderr)
            return 64
        key, value = pair.split("=", 1)
        entry[key] = value
    if _apply_flag(args):
        _sources(data).append(entry)
        _save_map(root, getattr(args, "map", None), data)
        print(f"added source {args.id}")
    else:
        print(f"dry-run: would add source {args.id} (pass --apply to write)")
        print(json.dumps(entry, indent=2))
    return 0


def _cmd_add_link(args: Any, root: Path, data: dict[str, Any]) -> int:
    if any(link["id"] == args.id for link in _links(data)):
        print(f"link already exists: {args.id}", file=sys.stderr)
        return 65
    entry = {"id": args.id, "from": args.src, "to": args.dst, "via": args.via}
    for pair in args.fields or []:
        if "=" not in pair:
            print(f"field must be key=value: {pair}", file=sys.stderr)
            return 64
        key, value = pair.split("=", 1)
        entry[key] = value
    if _apply_flag(args):
        _links(data).append(entry)
        _save_map(root, getattr(args, "map", None), data)
        print(f"added link {args.id}")
    else:
        print(f"dry-run: would add link {args.id} (pass --apply to write)")
        print(json.dumps(entry, indent=2))
    return 0


def _cmd_remove(args: Any, root: Path, data: dict[str, Any]) -> int:
    sources = _sources(data)
    links = _links(data)
    found = any(s["id"] == args.id for s in sources) or any(
        link["id"] == args.id for link in links
    )
    if not found:
        print(f"not found: {args.id}", file=sys.stderr)
        return 66
    if _apply_flag(args):
        data["sources"] = [s for s in sources if s["id"] != args.id]
        data["links"] = [link for link in links if link["id"] != args.id]
        _save_map(root, getattr(args, "map", None), data)
        print(f"removed {args.id}")
    else:
        print(f"dry-run: would remove {args.id} (pass --apply to write)")
    return 0


def handle_linkmap(args: Any, root: Path) -> int:
    action = getattr(args, "linkmap_action", None)
    if action is None:
        print(USAGE, file=sys.stderr)
        return 2
    data = _load_map(root, getattr(args, "map", None))

    if action == "list":
        return _cmd_list(data)
    if action == "show":
        return _cmd_show(data, getattr(args, "id", None))
    if action == "links":
        return _cmd_links(data, getattr(args, "source", None))
    if action == "validate":
        return _cmd_validate(data)
    if action == "add-source":
        return _cmd_add_source(args, root, data)
    if action == "add-link":
        return _cmd_add_link(args, root, data)
    if action == "remove":
        return _cmd_remove(args, root, data)
    print(USAGE, file=sys.stderr)
    return 2
