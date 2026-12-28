# Native session encoding replaces agent event records

Status: Accepted (explicit owner intent, recorded on the tracking issue for this change; supersedes the freeze policy recorded under #665)

Owner decision, in the owner's words: "Encode sessions into the repo natively, to amplify benefits from tooling like repo-wise, removing churn in development. The ledger, events and more have proven to more noise than usefulness when other tooling can do the hard work. Enforce the encoding to remove dependency on agent sessions and schedule the backup for agent session for removal, I don't any reason to query drifted/stale data with expensive time and compute heavy searches to determine why x was done instead of y. The bisecting and decision making is structurally gathered in the repo and can be analyzed with repowise and similar tooling. Important: user intent and agent reasoning should not be abandoned, hence deleting them. I think there should be a buffer of 10-50 (MAX) to be audited, but also recommend users/developers to do ongoing audits when 'settling' sessions."

## Decision

The named development convention of the new model, in the owner's words: the **ephemeral agent session** and **real-time repo state, development convention**. An agent session is disposable by design: it holds no durable identity in the repository, it encodes its intent, decisions and reasoning into the repo (commit messages, trailers, PR bodies, specs, issues) as it works, and then it is gone; nothing treats a session as a queryable long-lived record. A session is also **stateless before deletion** ("agent sessions being stateless before deletion"): by the time a session ends it must hold no state of its own — its intent, reasoning, decisions and any working context are already encoded in the repository or in disposable runtime state, so deleting the session loses nothing. The repository at any moment is the complete, current state: history questions are answered from the repo and GitHub as they are now, never from session-local or drifted snapshots.

A session's intent, decisions and reasoning live in the repository itself: the enforced `Agent-Session` commit trailer, decision-bearing commit messages, PR bodies, issues, and ADRs. History questions are answered from Git, GitHub and Repowise, not from agent session records. `agentctl context`/`trace` and `pr_review.py investigate` derive history from Git and GitHub (trailers, PRs, issues) and from the bounded buffer below; they no longer use the projection/catalog machinery over the old records.

Non-production code and config — agent tooling, scripts, harness config, specs, anything not shipped to users or external consumers — gets no deprecation path and no backwards compatibility, in the owner's words: "Dont deprecate or support backwards compatibility for non-prod code/config". When something is superseded it is removed outright in the same change: no deprecation notices, no compatibility shims, no dual-read legacy paths. This supersedes the deprecation wording of #665's requirement 3 ("Legacy commands print a deprecation notice before removal").

## Bounded audit buffer

`.agents/events/` is deleted. `.agents/ledger.jsonl` and `.agents/sessions/index.jsonl` are pruned to their most recent records and serve as a bounded audit buffer: at most 50 records total across both files (aim for the tens, not the cap). `scripts/agents/check_logs.py` fails when the buffer exceeds 50 records. Nothing writes to the buffer; agents prune it when settling a session.

## Consequences

- Existing records beyond the buffer are deleted as drifted history; their durable content was expected to be encoded in commits, PRs, issues and ADRs.
- When settling a session, agents encode anything of value into commits, PRs, issues or specs, then prune the buffer to the cap (AGENTS.md records the guidance).
- The agent-session transcript backup/archive (the archive bucket named by the transcript-archive pointers, plus the `agentctl sessions archive`/`fetch` machinery) is scheduled for removal, not deleted here: the bucket lives outside Git. Audit deadline 2027-01-24; removal date 2027-01-31. The tracking issue records the schedule for the owner to execute the final deletion.
