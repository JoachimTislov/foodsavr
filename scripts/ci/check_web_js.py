#!/usr/bin/env python3
"""Check the hand-written JavaScript under web/** (#964).

Dart analysis excludes web/**, so this is the gate for those files. It syntax-
checks every script with Node and requires the service-worker cache placeholder
that deploy stamping replaces.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from pathlib import Path

REQUIRED = (
    "web/receipt_ocr.js",
    "web/sw.js",
    "web/about/config.js",
    "web/about/landing.js",
)


def scripts(root: Path) -> list[Path]:
    web = root / "web"
    if not web.is_dir():
        return []
    return sorted(path for path in web.rglob("*.js") if path.is_file())


def check(root: Path) -> list[str]:
    errors: list[str] = []
    node = shutil.which("node")
    if node is None:
        return ["node is required to check web/** JavaScript"]

    found = scripts(root)
    if not found:
        errors.append(f"no JavaScript files under {root / 'web'}")
        return errors

    relative = {path.relative_to(root).as_posix() for path in found}
    for required in REQUIRED:
        if required not in relative:
            errors.append(f"missing {required}")

    worker = root / "web" / "sw.js"
    if worker.is_file() and "__BUILD_ID__" not in worker.read_text(encoding="utf-8"):
        errors.append("web/sw.js is missing the __BUILD_ID__ cache version placeholder")

    for path in found:
        result = subprocess.run(
            [node, "--check", str(path)],
            capture_output=True,
            text=True,
            check=False,
        )
        if result.returncode != 0:
            detail = (result.stderr or result.stdout).strip() or "syntax error"
            errors.append(f"{path.relative_to(root).as_posix()}: {detail}")
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    args = parser.parse_args(argv)
    errors = check(args.root.resolve())
    if errors:
        print("web JavaScript check failed:", file=sys.stderr)
        for error in errors:
            print(f"  {error}", file=sys.stderr)
        return 1
    print(f"web JavaScript check passed ({len(scripts(args.root.resolve()))} files)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
