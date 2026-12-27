---
name: knowledge
description: Pull intel about this repository from Repowise, Git, GitHub, and harness history, with each fact cited. Use when asking what exists, what depends on what, what is risky, why code exists, or what earlier sessions did.
metadata:
  audience: agent
  chain: "feedback, domain, decision, triage, diagnosing-bugs"
---

# Knowledge

Use Repowise first for repository structure, code history, and decisions. Use its MCP tools when available, or the CLI (`.agents/state/repowise/bin/repowise`) for search and history. When Repowise is unavailable (CI skips it), say so and search the code and Git history directly. Cite the file, decision, commit, or GitHub record supporting each answer.

| Question | Source |
| --- | --- |
| Where is this implemented, and what depends on it? | Repowise search, symbol, and dependency tools |
| Why did this code change? | Repowise `get_why` with `include: ["history"]` or `.agents/state/repowise/bin/repowise why <path> --full`, then `git show` or `git log -L` |
| Which session delivered a commit or PR? | Git `Agent-Session` trailers and `gh pr view <N> --json body,commits,closingIssuesReferences` |
| Which PR resolved an issue? | `gh issue view <N> --json body,closedByPullRequestsReferences` |
| What ran, and what checks passed? | `gh run view <run-id>` and `gh pr checks <N>`, plus result artifacts when available |
| How can I reopen a session? | Harness history using the session ID (sessions are ephemeral, ADR 0015); a buffer archive pointer exists but is scheduled for removal |

Sessions are ephemeral, stateless before deletion (their intent and context are already encoded in the repo or in disposable runtime state), and the repo is the real-time state (ADR 0015): answer from the repository and GitHub as they are now, never from session-local or drifted snapshots. Repowise indexes repository evidence. GitHub supplies live PR, issue and Actions links. Harness history supplies liveness, end times and sessions with no commits. Report missing evidence as unavailable. The deprecated `agentctl context` and `agentctl trace` read only the bounded audit buffer (at most 50 records, ADR 0015); they are not a history source.

## Settling a session

When finishing a session, encode anything of value into commits (decision-bearing messages), PR bodies, issues or specs, then prune the audit buffer so the ledger and session index together stay at or below 50 records (ADR 0015). `python3 scripts/agents/check_logs.py` reports the current count and fails above the cap.
