---
name: settle
description: Make the current session stateless before deletion, per ADR 0015. Use when a session is ending or about to be deleted, or when asked to settle, close out, or wrap up the session.
metadata:
  audience: agent
---

# Settle

A session is ephemeral and stateless before deletion (ADR 0015): by the time it ends, the repo and GitHub carry everything of value and the session itself holds nothing. Work the gates in order; each ends on a criterion, and every gap gets an action, not a note.

1. **Repo and worktree.** List what only this session holds: `git status` (uncommitted and untracked files), `git stash list` (stashes it created), and `git log --branches --not --remotes` (local commits). Encode each: keep-worthy changes are committed with `commit` and pushed; a branch still in flight gets its PR with `pr`; the rest is discarded deliberately. Done when the worktree is clean, no session stash remains, and every local commit is pushed or landed.
2. **Conversation-only value.** Sweep the session for decisions, reasoning, open questions, and follow-ups that exist only in the conversation. Encode each where it belongs: decision-bearing commits (`commit`), PR bodies (`pr`), issues (`issue`), or specs/ADRs (`spec`). Work another agent or human must continue is a handoff: package it with `onboard`, then keep settling. Done when nothing of value lives only in the conversation.
3. **PRs and runtime.** For each PR this session touched, record its state: merged, or in flight with its remaining blockers named, body current per `pr`. Release the watches you no longer actively monitor (the host's watch rules). Stop background tasks and subagents this session started. Done when no PR, watch, task, or subagent of this session is left running or unaccounted for.
4. **Audit buffer.** Run `python3 scripts/agents/check_logs.py`. It fails above the 50-record cap across `.agents/ledger.jsonl` and `.agents/sessions/index.jsonl`; prune both to the most recent records while over or near the cap (ADR 0015). Done when it passes.
5. **Verdict.** Close with an explicit summary. **Settled** names what is durably encoded and where, any remaining owner action, and that the session is safe to delete. **Blocked** adds the one blocker, who lifts it, and the next action — and still names what is already encoded.

Done when the verdict is settled, or blocked with its blocker, owner, and next action named.
