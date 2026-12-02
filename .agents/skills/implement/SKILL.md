---
name: implement
description: Implement an issue, ticket, or spec end to end. Use when asked to build work from an issue, a set of tickets, or a spec, including `triage/ready-for-agent` issues picked up by a runner.
metadata:
  audience: agent
  chain: "integration-flow"
---

# Implement

The issue tracker is configured in [.agents/tracker.md](../../tracker.md). Fetch any referenced issue and state its title before starting; when a reference is ambiguous, ask, or in a headless run record the blocker and stop.

Pick the mode from the work:

- **One ticket or issue** → build it here.
- **A spec whose tickets form a task graph** → orchestrate (below).

## One ticket

The path from issue to merged PR; each step names the skill that owns it.

1. Register the session with `--issue <n>` (`AGENTS.md`, Sessions); create the worktree with `make worktree name=<n>`; run `align` against the issue.
2. Load `flutter-standards` for Dart work. Build with `tdd` at the seams the ticket names; when it names none, pick the highest existing seam and state it.
3. Run single test files while working and `make check` at the end; add user-facing strings with `localization`.
4. Review with `pr-quality` against the branch base; fix its findings.
5. Commit with `commit`, including its event-file step; open the PR with `pr` against `develop`.
6. Link the PR per the host's rules and log it; commit and push that event file too, so the tree stays clean.
7. Finish with `pr-merge`: resolve review, get CI green, add `merge/auto`; the merge gate rebases and merges.

## Spec with tickets

The goal is the whole spec on one **integration branch**, every ticket resolved the way the tracker closes work. Tickets are a **task graph** with blocking edges; the **frontier** is every ticket whose blockers are done.

1. Read the spec and tickets to build the graph.
2. Optional: an exploration subagent saves notes outside the repo for the implementers to read.
3. Create the integration branch. Open a draft PR after the first merge (step 5), marked as closing the spec and tickets.
4. Start a fresh implementer subagent per frontier ticket, each in its own worktree branched from the integration branch, running the one-ticket steps 2–3 and rebasing onto the integration tip before reporting.
5. Land each finished ticket on the integration branch by fast-forward or rebase (no merge commits); start implementers for newly unblocked tickets.
6. When all tickets are done, run `pr-quality` on the integration branch and fix its findings in one fresh implementer.
7. Mark the draft PR ready, or report the integration branch; remove implementer worktrees.

Brief subagents with `onboard`: context pointers (spec, ticket, notes, commits), not copies.
