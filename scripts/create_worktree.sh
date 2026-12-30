#!/usr/bin/env bash
set -euo pipefail

# scripts/create_worktree.sh
# Creates a Git worktree for a specific branch or issue and symlinks essential local-only files.

if [[ $# -lt 1 ]]; then
    echo "Usage: $0 <branch-name-or-issue-number> [worktree-path] [task-description]"
    exit 1
fi

INPUT="$1"
TARGET_DIR="${2:-}"
TASK_DESC="${3:-}"

# A new branch must start at the integration branch tip, never at a stale local HEAD.
echo "Fetching origin..."
if ! git fetch --quiet origin; then
    echo "Could not fetch origin; refusing to create a branch from a stale local tip." >&2
    exit 1
fi
BASE_REF="origin/develop"
if ! git rev-parse --verify --quiet "$BASE_REF" >/dev/null; then
    echo "Cannot resolve $BASE_REF after fetch; refusing to create a branch from a stale local tip." >&2
    exit 1
fi

BRANCH_NAME=""
CREATE_BRANCH=false

# If input is exactly digits, treat it as an issue number
if [[ "$INPUT" =~ ^[0-9]+$ ]]; then
    ISSUE_NUM="$INPUT"
    echo "Fetching issue #$ISSUE_NUM..."
    TITLE=$(gh issue view "$ISSUE_NUM" --json title -q .title 2>/dev/null || echo "")
    if [[ -z "$TITLE" ]]; then
        echo "Could not fetch issue #$ISSUE_NUM"
        exit 1
    fi
    
    SANITIZED_TITLE=$(echo "$TITLE" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g' | sed -E 's/^-+|-+$//g')
    BRANCH_NAME="issue-${ISSUE_NUM}-${SANITIZED_TITLE}"
    if ! git show-ref --verify --quiet "refs/heads/$BRANCH_NAME" && ! git show-ref --verify --quiet "refs/remotes/origin/$BRANCH_NAME"; then
        CREATE_BRANCH=true
    fi
else
    BRANCH_NAME="$INPUT"
    # Determine if branch exists locally or remotely
    if ! git show-ref --verify --quiet "refs/heads/$BRANCH_NAME" && ! git show-ref --verify --quiet "refs/remotes/origin/$BRANCH_NAME"; then
        CREATE_BRANCH=true
    fi
fi

# Determine default target dir if not provided
if [[ -z "$TARGET_DIR" ]]; then
    TARGET_DIR="../$BRANCH_NAME"
fi

echo "Creating worktree for branch '$BRANCH_NAME' at '$TARGET_DIR'..."

if [[ "$CREATE_BRANCH" == true ]]; then
    echo "Creating branch '$BRANCH_NAME' from $BASE_REF ($(git rev-parse --short "$BASE_REF"))..."
    git worktree add --no-track -b "$BRANCH_NAME" "$TARGET_DIR" "$BASE_REF"
else
    git worktree add "$TARGET_DIR" "$BRANCH_NAME"
fi

echo "Symlinking essential environment files..."
SOURCE_DIR=$(git rev-parse --show-toplevel)
bash "$SOURCE_DIR/scripts/link_local_files.sh" "$TARGET_DIR" "$SOURCE_DIR"

echo "Fetching dependencies in new worktree..."
FLUTTER_BIN=$(python3 "$SOURCE_DIR/scripts/ci/local_ci.py" --flutter-bin)
cd "$TARGET_DIR" || exit 1
"$FLUTTER_BIN" pub get
git checkout -- analysis_options.yaml pubspec.lock 2>/dev/null || true

echo "Generating code (build_runner) in new worktree..."
DART_BIN="$(dirname "$(readlink -f "$FLUTTER_BIN")")/dart"
"$DART_BIN" run build_runner build --delete-conflicting-outputs || {
    echo "build_runner failed; worktree exists at $TARGET_DIR. Rerun 'dart run build_runner build --delete-conflicting-outputs' there." >&2
    exit 1
}

# Repowise is normally installed by .githooks/post-checkout during `git worktree add`.
# Re-ensure here so clones without hooksPath still get a usable index.
echo "Ensuring Repowise index for this worktree..."
python3 "$TARGET_DIR/scripts/setup/repowise_tool.py" ensure --soft || {
    echo "repowise ensure failed; worktree exists at $TARGET_DIR. Rerun './foodsavr setup knowledge setup' there." >&2
}

echo "Worktree ready at $TARGET_DIR"

if [[ -n "$TASK_DESC" ]]; then
    echo "Starting background agent in worktree with task: $TASK_DESC"
    gemini -p "$TASK_DESC" &
else
    echo "To start an agent in this worktree manually, run:"
    echo "   cd \"$TARGET_DIR\" && gemini -p \"your task description\" &"
fi
