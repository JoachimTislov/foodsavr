#!/usr/bin/env bash
# Open the agent's context in the owner's Neovim (Linux, tmux, kitty, Neovim 0.12+).
#
#   open.sh <path[:line]>...      files, cursor on line
#   open.sh --qf <file>           findings as a quickfix list (path:line:col: message)
#   open.sh --diff [rev]          diffview against rev (default: merge base with origin's default branch)
#   open.sh --pr [n]              octo PR view (default: the current branch's PR)
#   open.sh --issue <n>           octo issue view
#
# One server per repository at $XDG_RUNTIME_DIR/nvim-<repo>.sock: reused when running,
# otherwise started in a new tmux window (attached session) or a kitty window.
set -euo pipefail
[ "$#" -gt 0 ] || { sed -n 4,9p "$0" >&2; exit 2; }

repo="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
sock="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/nvim-$(basename "$repo").sock"
flutter=""; [ -f "$repo/pubspec.yaml" ] && flutter="NVIM_FLUTTER=1"

files=(); cmds=()
case "$1" in
  --qf)    [ -f "${2:-}" ] || { echo "--qf needs a file" >&2; exit 2; }
           cmds+=("cgetfile $(realpath "$2") | copen") ;;
  --diff)  base="${2:-}"
           if [ -z "$base" ]; then
             default="origin/$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name 2>/dev/null || git -C "$repo" symbolic-ref -q --short refs/remotes/origin/HEAD | sed 's|^origin/||')"
             base="$(git -C "$repo" merge-base "$default" HEAD)"
           fi
           cmds+=("DiffviewOpen $base") ;;
  --pr)    n="${2:-$(gh pr view --json number -q .number)}"; cmds+=("Octo pr edit $n") ;;
  --issue) [ -n "${2:-}" ] || { echo "--issue needs a number" >&2; exit 2; }
           cmds+=("Octo issue edit $2") ;;
  *)       for target in "$@"; do
             file="${target%%:*}"; line="${target#"$file"}"; line="${line#:}"
             files+=("$(realpath "$file")")
             [ -n "$line" ] && cmds+=("edit $(realpath "$file") | ${line%%:*}")
           done ;;
esac

if [ -S "$sock" ] && nvim --server "$sock" --remote-expr '1' >/dev/null 2>&1; then
  for file in "${files[@]}"; do nvim --server "$sock" --remote "$file"; done
  for cmd in "${cmds[@]}"; do nvim --server "$sock" --remote-send "<C-\\><C-N>:${cmd}<CR>"; done
  echo "opened in running Neovim ($sock)"
  exit 0
fi
rm -f "$sock"

launch=(env $flutter nvim --listen "$sock")
for file in "${files[@]}"; do launch+=("$file"); done
for cmd in "${cmds[@]}"; do launch+=(-c "$cmd"); done
quoted="$(printf '%q ' "${launch[@]}")"
[ -n "${NVIM_OPEN_DRY_RUN:-}" ] && { echo "$quoted"; exit 0; }

if tmux has-session 2>/dev/null; then
  tmux new-window -c "$repo" -n nvim "$quoted"
  echo "opened in a new tmux window ($sock)"
elif command -v kitty >/dev/null; then
  setsid kitty --directory "$repo" sh -c "$quoted" >/dev/null 2>&1 &
  echo "opened in a new kitty window ($sock)"
else
  echo "no tmux session or kitty; run: $quoted" >&2
  exit 1
fi
