---
name: nvim
description: "Open the current context in the owner's Neovim: files, findings, the branch diff, a PR, or an issue."
disable-model-invocation: true
argument-hint: "paths, path:line, findings, diff [rev], pr [n], or issue <n> (default: the files in focus)"
metadata:
  audience: human
---

# Nvim

Built for the owner's setup: Linux, tmux, kitty, Neovim 0.12 with diffview, octo, and mini.pick. The script keeps one Neovim server per worktree (`$XDG_RUNTIME_DIR/nvim-<worktree>.sock`), sends to it when running, and otherwise starts it in a new tmux window (kitty window when no tmux session is attached), with `NVIM_FLUTTER=1` in a Flutter repo.

Pick the mode from the argument, or from what is in focus when none is given:

| Context | Command |
|---|---|
| files, lines | `.agents/skills/nvim/scripts/open.sh <path[:line]>...` |
| findings (review, analyzer, failing tests) | write `path:line:col: message` lines to a scratchpad file, then `open.sh --qf <file>` |
| the branch's changes | `open.sh --diff [rev]` (default: merge base with the remote default branch) |
| a PR, its threads | `open.sh --pr [n]` |
| an issue | `open.sh --issue <n>` |

Report what opened and where. On failure, report the script's message; the host setup is the owner's, so change nothing outside the repo. `NVIM_OPEN_DRY_RUN=1` prints the launch command without opening.
