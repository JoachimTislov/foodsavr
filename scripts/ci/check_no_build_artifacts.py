#!/usr/bin/env python3
"""Fail if any banned build artifact is tracked or staged.

Catches `git add -f` bypasses of the .gitignore rules for *.apk, *.aab and
artifacts/. Run by local_ci.py pre-push with the changed files; with no
arguments it scans every tracked file.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BANNED_SUFFIXES = (".apk", ".aab")
BANNED_DIRS = ("artifacts/",)


def is_banned(path: str) -> bool:
    return path.endswith(BANNED_SUFFIXES) or path.startswith(BANNED_DIRS)


def main(argv: list[str]) -> int:
    if argv:
        offenders = [f for f in argv if is_banned(f)]
    else:
        tracked = subprocess.run(
            ["git", "-C", str(ROOT), "ls-files"], capture_output=True, text=True, check=True
        ).stdout.splitlines()
        offenders = [f for f in tracked if is_banned(f)]
    if offenders:
        print("build artifacts are banned from the repo (.gitignore; ship them via "
              "CI artifacts or GitHub Releases):")
        for f in offenders:
            print(f"  {f}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
