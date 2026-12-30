#!/usr/bin/env bash
set -euo pipefail

# scripts/link_local_files.sh <target-dir> [source-dir] [--bisect] [--quiet]
# In bisect mode, include untracked paths at older commits and emit created paths
# on stdout so the caller can remove the links before the next checkout.
# Symlinks ignored, local-only files (env, Firebase config) from the main checkout into a worktree.
# Shared by scripts/create_worktree.sh, scripts/git_bisect.py, and ./foodsavr run emulators start.
# --quiet suppresses "Skipped" lines for files the main checkout does not have.

QUIET=0
POSITIONAL=()
for arg in "$@"; do
    case "$arg" in
        --quiet) QUIET=1 ;;
        *) POSITIONAL+=("$arg") ;;
    esac
done
if [[ ${#POSITIONAL[@]} -lt 1 ]]; then
    echo "Usage: $0 <target-dir> [source-dir] [--bisect] [--quiet]" >&2
    exit 1
fi
TARGET_DIR="${POSITIONAL[0]}"
SOURCE_DIR="${POSITIONAL[1]:-$(git rev-parse --show-toplevel)}"
MODE="${POSITIONAL[2]:-}"
MAIN_DIR=$(git -C "$SOURCE_DIR" worktree list --porcelain | sed -n '1s/^worktree //p')

LINK_MAP=(
    ".gemini/policies:$HOME/.gemini/policies"
    ".env:$MAIN_DIR/.env"
    "assets/.env:$MAIN_DIR/assets/.env"
    "firebase.json:$MAIN_DIR/firebase.json"
    ".firebaserc:$MAIN_DIR/.firebaserc"
    "firestore.rules:$MAIN_DIR/firestore.rules"
    "firestore.indexes.json:$MAIN_DIR/firestore.indexes.json"
    "storage.rules:$MAIN_DIR/storage.rules"
    "android/app/google-services.json:$MAIN_DIR/android/app/google-services.json"
    "ios/Runner/GoogleService-Info.plist:$MAIN_DIR/ios/Runner/GoogleService-Info.plist"
    "macos/Runner/GoogleService-Info.plist:$MAIN_DIR/macos/Runner/GoogleService-Info.plist"
    # Share the pinned Repowise CLI/venv from the main clone; each worktree still
    # builds its own .repowise/ index via ./foodsavr setup knowledge setup.
    ".agents/state/repowise:$MAIN_DIR/.agents/state/repowise"
)

for entry in "${LINK_MAP[@]}"; do
    DEST_REL="${entry%%:*}"
    SRC="${entry#*:}"
    DEST="$TARGET_DIR/$DEST_REL"
    if [[ -e "$DEST" || -L "$DEST" ]]; then
        continue
    fi
    if [[ "$MODE" == "--bisect" ]]; then
        if git -C "$TARGET_DIR" ls-files --error-unmatch -- "$DEST_REL" >/dev/null 2>&1; then
            continue
        fi
    elif ! git -C "$TARGET_DIR" check-ignore -q -- "$DEST_REL"; then
        continue
    fi
    if [[ "$SRC" == "$MAIN_DIR/"* && ! -e "$SRC" ]]; then
        SRC="$SOURCE_DIR/$DEST_REL"
    fi
    if [[ -e "$SRC" ]]; then
        mkdir -p "$(dirname "$DEST")"
        ln -s "$SRC" "$DEST"
        if [[ "$MODE" == "--bisect" ]]; then
            printf '%s\n' "$DEST_REL"
            printf 'Linked local file: %s\n' "$DEST_REL" >&2
        else
            echo "  Symlinked: $DEST_REL"
        fi
    elif [[ "$MODE" != "--bisect" && "$QUIET" -eq 0 ]]; then
        echo "  Skipped: $DEST_REL (not found)"
    fi
done
