---
name: commit
description: Commit repository changes with FoodSavr conventions. Use whenever you create a git commit.
metadata:
  audience: agent
  chain: "pr, pr-resolve, implement, settle"
---

# Commit

Branch, `./foodsavr check`, push, and rebase rules are in `AGENTS.md` (Workflow).

1. Review `git status` and `git diff`; stage only the task's files. Formatting and lint fixes go in the same commit as the change they follow.
2. Write a Conventional Commit subject (`type(scope): summary`, for example `fix(router): handle auth redirect`) and a body giving the one- or two-line reason for the approach.
3. End with the trailers: `Agent-Session` (written by the `prepare-commit-msg` hook from the detected session) and the co-author trailer your harness requires.
4. Commit with a bounded `timeout` and `< /dev/null`, then verify the trailer in the commit message. Use `git switch` / `git switch -c` for branches (AGENTS.md local-shell).
