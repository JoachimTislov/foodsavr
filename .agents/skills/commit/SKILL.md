---
name: commit
description: Commit repository changes with FoodSavr conventions. Use whenever you create a git commit.
metadata:
  audience: agent
  chain: "pr, pr-resolve, implement"
---

# Commit

Branch, `make check`, push, and rebase rules are in `AGENTS.md` (Workflow).

1. Review `git status` and `git diff`; stage only the task's files. Formatting and lint fixes go in the same commit as the change they follow.
2. Write a Conventional Commit subject (`type(scope): summary`, for example `fix(router): handle auth redirect`) and a body giving the one- or two-line reason for the approach.
3. End with the trailers: `Agent-Session` (written by the `prepare-commit-msg` hook from the registered session) and the co-author trailer your harness requires.
4. Commit, then log it (`agentctl log '...' --commit <sha>`) and add the SHA to the session record (`sessions register --session-id ... --commit <sha>`).
5. Those two calls write new files under `.agents/events/`, and the pre-push `clean` check refuses untracked files. Commit them as `chore(agents): log <ref>` before pushing; do not log that log commit.
