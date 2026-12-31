#!/usr/bin/env bash
set -euo pipefail

# scripts/bootstrap_worktree.sh <worktree-dir> [source-dir]
# Ad-hoc slow setup for a worktree: dependency fetch, code generation, Repowise
# index. create_worktree.sh runs this in the background right after `git
# worktree add`; agents can also run it on demand in a worktree that needs a
# full bootstrap (e.g. after the background run failed or was skipped).

if [[ $# -lt 1 ]]; then
    echo "Usage: $0 <worktree-dir> [source-dir]"
    exit 1
fi

TARGET_DIR="$1"
SOURCE_DIR="${2:-$(git -C "$TARGET_DIR" rev-parse --show-toplevel)}"

cd "$TARGET_DIR"

echo "Fetching dependencies in $TARGET_DIR..."
FLUTTER_BIN=$(python3 "$SOURCE_DIR/scripts/ci/local_ci.py" --flutter-bin)
"$FLUTTER_BIN" pub get
git checkout -- analysis_options.yaml pubspec.lock 2>/dev/null || true

echo "Generating code (build_runner) in $TARGET_DIR..."
DART_BIN="$(dirname "$(readlink -f "$FLUTTER_BIN")")/dart"
"$DART_BIN" run build_runner build --delete-conflicting-outputs || {
    echo "build_runner failed; rerun 'dart run build_runner build --delete-conflicting-outputs' in $TARGET_DIR." >&2
    exit 1
}

# Repowise is normally installed by .githooks/post-checkout during `git worktree add`.
# Re-ensure here so clones without hooksPath still get a usable index.
echo "Ensuring Repowise index for $TARGET_DIR..."
python3 "$TARGET_DIR/scripts/setup/repowise_tool.py" ensure --soft || {
    echo "repowise ensure failed; rerun './foodsavr setup knowledge setup' in $TARGET_DIR." >&2
}

echo "Bootstrap complete for $TARGET_DIR"
