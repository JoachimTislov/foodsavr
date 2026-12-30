---
name: pr-merge
description: Finish a pull request until it can merge: finalize scope, resolve review comments, get CI green, and hand it to the merge gate. Use when a PR should be finalized or merged, for a queue of PRs, and for Dependabot PR updates.
argument-hint: "PR number(s) or objective (default: the current branch's PR)"
metadata:
  audience: agent
  chain: "integration-flow, bug-fix"
---

# PR merge

The merge gate (ADR 0006) does the merging; this skill makes a PR mergeable and hands it over. The merge path, ownership, and the rebase rule are in `AGENTS.md` (Integration).

## Per PR, in dependency order

For more than one PR, start from the `pr-integrate` map: it names each PR's owner session, unmet requirements, and order.

1. **Own it.** Only the PR’s owner session writes to it. Find the owner with `pr-integrate`. Send findings to the owning session for another session’s PR. See [session coordination](../align/COORDINATION.md). Convert the PR to draft before resuming work, then fetch.
2. **Finalize scope.** Run `align` against the originating issue: the diff delivers its acceptance criteria or an agreed phase of them. Unfinished promised work is a blocker, not a follow-up.
3. **Resolve comments.** `pr-comments` lists what is open; `pr-resolve` works through it. Threads waiting on an owner decision stay open with a reply.
4. **Quality.** Run `pr-quality` on the head; fix its failing criteria.
5. **CI green.** Watch the checks for the current head. Fix failures with focused commits, using `pipeline-efficiency` for CI causes; repeated failures on the same cause follow the two-failure rule (`AGENTS.md`, Workflow). Missing or skipped required checks are not passing. Green is one rule ([Green CI](../../../specs/ci-workflows.md#green-ci)): `python3 scripts/github/checks.py ready <PR>` exits 0 and names the head SHA. Pending or failed third-party and advisory checks (classes in `.github/check-classes.json`) do not block; the gate follows up a GitGuardian finding.
6. **Hand over.** Keep the body current per `pr` (its `**Door:**` and `**Blast Radius:**` declare the merge path), mark it ready for review, and watch the gate until the PR reports `MERGED`. No label opts it in (#625). A PR the gate reports as `owner merge` ([.agents/reviews/owner-merge.json](../../reviews/owner-merge.json)) stays ready: the gate keeps it rebased and validated and names its remaining blocker, and the owner merges it. While the ADR 0012 switch (`RISK_BYPASS=<severity>;<until-date>`) is active, the owner-merge holds at or below that severity do not hold unless a kept hold applies. With `AUTO_MERGE` off the gate merges nothing; with `AGENT_REVIEW` off it merges without an agent-review attestation.

Any merge outside the gate (owner merge with `./foodsavr pr merge --pr <PR>`, native auto-merge) runs `python3 scripts/github/checks.py ready <PR>` first and merges only on exit 0, with `--match-head-commit` set to the SHA it printed. Merging with a blocking check pending or red is a defect.

Re-read head, base, checks, and threads after every push or wake: new commits invalidate readiness. After each merge, re-evaluate PRs stacked on it.

A PR is mergeable when: scope matches its issue, no unresolved thread lacks a reply, `pr-quality` is `ready`, `checks.py ready` exits 0 on the current head, and it is not draft.

## Dependabot PR updates

Post `@dependabot rebase` as a PR comment and wait for the bot and CI; never rebase, force-push, or edit a Dependabot branch yourself. If the bot refuses, report the blocker. A failure a rebase does not fix (for example a version-solving conflict with an SDK-pinned package) is closed with a comment stating the cause and the condition for retrying.

## Finish

Done when every in-scope PR is merged with its SHA reported, or has a named blocker, owner, and next action.
