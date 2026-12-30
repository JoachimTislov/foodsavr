---
name: implement
description: Implement an issue, ticket, or spec end to end. Use when asked to build work from an issue, a set of tickets, or a spec, including `triage/ready-for-agent` issues picked up by a runner.
metadata:
  audience: agent
  chain: "integration-flow, bug-fix"
---

# Implement

The issue tracker is configured in [.agents/tracker.md](../../tracker.md). Fetch any referenced issue and state its title before starting; when a reference is ambiguous, ask, or in a headless run record the blocker and stop.

Completion is issue/PR state, linked children, and numbered acceptance criteria — not GitHub task-list checkboxes. Ignore `- [ ]` / `- [x]` when deciding what remains open; a closed child is done even if a parent epic still shows an unchecked box for it ([specs/agent-system.md](../../../specs/agent-system.md#25-issue-completion-ignore-github-checkboxes)).

Pick the mode from the work:

- **One ticket or issue** → build it here.
- **A spec whose tickets form a task graph** → orchestrate (below).

## One ticket

The path from issue to merged PR; each step names the skill that owns it.

1. Create the worktree with `./foodsavr work worktree <n>` and run `align` against the issue.
2. Load `flutter-standards` for Dart work. Build with `tdd` at the seams the ticket names; when it names none, pick the highest existing seam and state it.
3. Run single test files while working and `./foodsavr check` at the end; add user-facing strings with `localization`.
4. Review with `pr-quality` against the branch base; fix its findings.
5. Commit with `commit`, then open the PR with `pr` against `develop`.
6. Link the PR per the host’s rules.
7. Finish with `pr-merge`: resolve review, get CI green, mark the PR ready; the merge gate rebases and merges it, or reports it as `owner merge`.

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
