---
name: knowledge
description: Pull intel about this repository from its indexes (repowise, the agentctl catalog, git history) instead of rereading the code, with each fact cited. Use when asking what exists, what depends on what, what is risky, why code exists, or what earlier sessions did.
metadata:
  audience: agent
  chain: "feedback, domain, decision, triage, diagnosing-bugs"
---

# Knowledge

Indexes answer in one call what a code read answers in ten. They are read-only projections: nothing learned here is written back as knowledge; what is worth keeping goes to `specs/` through `spec`.

## Route the question

Ask the cheapest source that answers it:

| Question | Source |
|---|---|
| what earlier sessions, runs, or ledger events did | `scripts/agents/agentctl context "<topic>"`, `agentctl runs list` |
| why a commit, PR, issue, or line exists | `agentctl trace <commit\|#N\|path:line\|run\|session>` |
| where a term appears in docs, specs, or records | `agentctl query "<terms>"` |
| architecture, entry points, module map | repowise `get_overview` |
| callers, owners, tests, governing decisions for files or symbols | repowise `get_context(targets)` |
| what breaks or is risky if X changes | repowise `get_risk`, `get_change_risk(<rev>)` |
| why code is shaped this way | repowise `get_why`, then `agentctl trace` |
| dead code, health, doc drift | repowise `get_dead_code`, `get_health` |
| a question none of the above settles | repowise `get_answer`, then the code |

Repowise is reached through its MCP tools when the harness has them, otherwise its CLI (`repowise search`, `repowise --help`). Missing or stale indexes: `make knowledge` refreshes both; `make knowledge-setup` installs the pinned repowise. When repowise is unavailable, say so and fall back to `agentctl` and the code.

## Use the answer

- **Cite**: every fact carries its source (tool and query, or `path:line`) and the commit it was indexed at.
- **Verify before acting**: an indexed fact is a lead. Before an edit, a decision, or a claim to the owner rests on it, confirm it against the code or source at `HEAD`. Orientation needs no check.
- **Compress**: return the facts the caller asked for, not the tool's whole answer.

Done when the question is answered with cited facts, and each fact that drives an action is verified at `HEAD`.
