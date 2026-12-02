---
name: pr-merge
description: Finish a pull request until it can merge: finalize scope, resolve review comments, get CI green, and hand it to the merge gate. Use when a PR should be finalized or merged, for a queue of PRs, and for Dependabot PR updates.
argument-hint: "PR number(s) or objective (default: the current branch's PR)"
metadata:
  audience: agent
  chain: "integration-flow"
---

# PR merge

The merge gate (ADR 0006) does the merging; this skill makes a PR mergeable and hands it over. Labels, ownership, and the rebase rule are in `AGENTS.md` (Integration).

## Per PR, in dependency order

For more than one PR, start from the `pr-integrate` map: it names each PR's owner session, unmet requirements, and order.

1. **Own it.** Only the PR's owner session writes to it. Find the owner with `scripts/agents/agentctl context "<PR or branch>"`; another session's PR gets your findings, not your pushes. Coordinating with other sessions: [align/COORDINATION.md](../align/COORDINATION.md). Remove `merge/auto` before resuming work, then fetch.
2. **Finalize scope.** Run `align` against the originating issue: the diff delivers its acceptance criteria or an agreed phase of them. Unfinished promised work is a blocker, not a follow-up.
3. **Resolve comments.** `pr-comments` lists what is open; `pr-resolve` works through it. Threads waiting on an owner decision stay open with a reply.
4. **Quality.** Run `pr-quality` on the head; fix its failing criteria.
5. **CI green.** Watch the checks for the current head. Fix failures with focused commits, using `pipeline-efficiency` for CI causes; after two consecutive failures on the same cause, stop and ask (headless: record the blocker). Missing or skipped required checks are not passing.
6. **Hand over.** Keep the body current per `pr`, mark it ready (not draft), add `merge/auto`, and watch the gate until the PR reports `MERGED`. A human-merge PR (`risk/security`, security paths, one-way doors) keeps the label and waits for the owner.

Re-read head, base, checks, and threads after every push or wake: new commits invalidate readiness. After each merge, re-evaluate PRs stacked on it.

A PR is mergeable when: scope matches its issue, no unresolved thread lacks a reply, `pr-quality` is `ready`, required checks are green on the current head, and it is not draft.

## Dependabot PR updates

Post `@dependabot rebase` as a PR comment and wait for the bot and CI; never rebase, force-push, or edit a Dependabot branch yourself. If the bot refuses, report the blocker. A failure a rebase does not fix (for example a version-solving conflict with an SDK-pinned package) is closed with a comment stating the cause and the condition for retrying.

## Finish

Done when every in-scope PR is merged (report its SHA, and log it with `agentctl log ... --pr '#N' --commit <sha>`) or has a named blocker, owner, and resume condition.
