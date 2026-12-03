---
name: pr-integrate
description: Map every open pull request to its owner session, its unmet merge requirements, and the next action and actor, as one integration map. Use before finishing or merging several PRs, to see what blocks the PR queue, or to find who owns a PR.
argument-hint: "label (optional): map only PRs that carry it or close an issue carrying it (default: every open PR)"
metadata:
  audience: agent
  chain: "integration-flow, pr-merge"
---

# PR integrate

Read-only: produce the **integration map**, one row per open PR, so the agents that finish PRs (`pr-merge`) and the owner know exactly who acts next and on what. Write nothing to PRs here; the only write is the log event.

## 1. Snapshot the queue

Paginate every list:

```sh
gh pr list --state open --limit 1000 --json number,title,headRefName,headRefOid,baseRefName,isDraft,mergeStateStatus,reviewDecision,labels,author,isCrossRepository,body,updatedAt
GITHUB_REPOSITORY=$(gh repo view --json nameWithOwner -q .nameWithOwner) \
  SELF_MANAGED_MERGE=$(gh variable get SELF_MANAGED_MERGE) \
  python3 scripts/github/merge_gate.py   # dry run with CI's mode: the gate's verdict per PR
gh variable get RISK_BYPASS_UNTIL   # ADR 0012 switch
```

With a scope label, keep only PRs that carry it or whose `Closes #N` issue carries it. Done when every PR in scope has its head SHA, base, labels, and the gate's verdict; the gate skips PRs not based on `develop`, so a stacked PR records `stacked on #<parent>` instead.

## 2. Identify the owner session

Per PR, in order, stopping at the first hit:

1. `scripts/agents/agentctl trace '#N'` and `scripts/agents/agentctl context '#N'`: sessions registered with `--pr`, and the `Agent-Session` trailers on its commits.
2. The head branch: `scripts/agents/agentctl context '<headRefName>'`; in T3, the thread whose worktree holds that branch.
3. The author: Dependabot and other bots own their own PRs; a human author with no session is `owner: human`.

Record liveness the way [align/COORDINATION.md](../align/COORDINATION.md#discover-owners) defines it: `active`, `waiting`, `finished`, or `unknown`. A `finished` or `unknown` owner leaves the PR **orphaned**; an orphan may be adopted by the next session that registers with `--pr`, after the attempted handoff is recorded.

Cooperation is the default: every `active` or `waiting` owner is contacted before the map is final. Send each one its PR rows in the COORDINATION.md handoff format through the host's session messaging (T3: the owner's thread; locally: `ListAgents` and `SendMessage`), and record its reply (`ready at <sha>`, `working`, or `hold: <reason>`) in the row. A coordinator that already owns the scope receives the whole map instead and decides; silence leaves the row `unconfirmed`, never transfers ownership.

## 3. List unmet requirements

Check each requirement against the current head; the source of each rule is linked, never restated:

| Requirement | Source | Check |
|---|---|---|
| Not draft, same repository, trusted author | [specs/agent-system.md](../../../specs/agent-system.md#31-trusted-author-auto-merge--adaptive-review-policy) | snapshot fields |
| Scope delivers the linked issue | `pr-merge`, step 2 | `Closes #N` / `Part of #N` present |
| No unresolved thread, no changes requested | ADR 0006 | `gh pr view N --json reviewDecision`; threads via GraphQL `pullRequest.reviewThreads { isResolved }` (paginated) |
| Every check green on the head | ADR 0006 | `gh pr checks N` |
| Up to date with base, no conflicts | `AGENTS.md`, Workflow | `mergeStateStatus` (`BEHIND`, `DIRTY`) |
| Review tier met | `scripts/github/pr_review.py` | gate verdict |
| Stack parent merged | `queue-planner`, Lock | base is not `develop` |
| `merge/auto` present | `AGENTS.md`, Integration | labels |
| Human merge (`risk/security`, security paths, one-way door) | ADR 0006 | gate verdict |

A human-merge requirement counts as met while the ADR 0012 switch is active; mark it `bypass` so the merging agent logs it.

## 4. Assign the next action

One action per PR, the first unmet requirement in table order, with its actor:

- **owner session** when it is `active` or `waiting`: send it the finding (COORDINATION.md handoff format); never push to its branch.
- **adopter** for orphans: the next integrating session.
- **gate** when only `merge/auto` ordering remains.
- **owner (human)** only for what ADR 0012 keeps manual, or every human-merge PR while the switch is inactive.

Integration order: stack parents before children, then the gate's order (oldest opted-in first). Flag open PRs from one owner that share an area, door, and review tier and have no green Validation yet as **fold** candidates for that owner (`pipeline-efficiency`, rule 7).

## 5. Report

Output the map as a table: `PR | head | owner session (liveness) | unmet requirements | next action | actor`. Then log it: `scripts/agents/agentctl log 'integrate: map of <n> PRs (<ready> ready, <blocked> blocked)'`.

Done when every open PR has a row with a named actor; a PR with no determinable owner is listed as orphaned, never skipped.
