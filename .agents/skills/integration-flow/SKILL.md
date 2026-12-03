---
name: integration-flow
description: Run the continuous integration flow over the queue, or one label's slice of it, without owner input: integrate open PRs, validate every available issue in one pass, batch and implement the valid ones, and track each pass on the flow tracker issue. Use when asked to run, plan, or validate the queue end to end, or to keep work flowing unattended.
argument-hint: "label (optional): scope the pass to issues and PRs with this label (default: the whole queue)"
metadata:
  audience: agent
---

# Integration flow

One **pass** moves the whole queue one step: in-flight PRs toward merge, every available issue to a verdict, and the valid ones into a batch. Passes repeat until the queue is drained or only owner work remains. The tracker, labels, and the flow tracker issue are configured in [.agents/tracker.md](../../tracker.md#flow-operations); the execution boundary is ADR 0003, widened while the ADR 0012 switch is active ([specs/decisions/0012-pre-production-risk-bypass.md](../../../specs/decisions/0012-pre-production-risk-bypass.md)).

## Scope

The optional **scope label** (for example `area/ui` or a theme label) narrows the pass: only issues carrying it are selected, and only PRs that carry it or close such an issue are integrated. Each scope has its own flow tracker issue (`Integration flow: <label>`; the unscoped one is `Integration flow`), so scoped passes run in parallel in separate sessions without overlapping. Pass the label on to `queue-planner` and `pr-integrate`, and announce it in `align`. Without a label the pass covers the whole queue.

## 0. Join the fleet

1. Register the session (`AGENTS.md`, Sessions).
2. Read the switch: `gh variable get RISK_BYPASS_UNTIL`; active when it is today or later and no production release has shipped (ADR 0012 ends at the earlier of the two). Read the open flow tracker issue: the previous pass, its carry-over, and the session that ran it.
3. Discover every other live session (host session listing, `scripts/agents/agentctl context "integration flow"`, open PR owners) and run `align` with each: announce this pass's scope, agree one flow coordinator (an active coordinator from the tracker keeps the role; this session asks to join it), and split the work so no two sessions own the same PR or issue. Done when every live session has acknowledged the split or is recorded `unconfirmed`, and its work is excluded from this pass.

## 1. Integrate in-flight work

Existing PRs come first (`AGENTS.md`, Workflow). Run `pr-integrate` for the integration map, then work each row this session owns or adopts with `pr-merge`, in the map's order. Rows owned by other sessions get their finding sent, not pushes. Under an active switch, merge human-merge rows per ADR 0012 and log each bypass. Done when every row is merged, handed to the gate, or carries a named actor and resume condition.

## 2. Validate the queue

**Available** issues: open, carrying the scope label when one is given, no open blocker, no assignee or active owner session, and no open PR implementing them. Validate every one, paginating; the pass is exhaustive, never sampled.

For each, run `triage` and record one verdict:

| Verdict | Action |
|---|---|
| `ready` | brief written; queued for step 3, unlabeled (the label is applied there) |
| `done` | already delivered: comment the commit or PR, close |
| `duplicate` | comment the original, close |
| `stale` | the claim no longer holds on `develop`: comment the evidence, close as not planned |
| `split` | larger than one context window: listed for the owner's `/to-tickets` |
| `owner` | needs owner intent (ADR 0002 decision, new spec concept, or an action ADR 0012 keeps manual): label `triage/ready-for-human` and post the question |
| `needs-info` | the question that unblocks it is posted |

Done when every available issue has a verdict with evidence.

## 3. Batch and run

Hand the `ready` issues to `queue-planner` (it owns footprints, locks, stacking, and the batch issue); integration speed is set by the number of PRs, so its lanes fold small related issues into one integration unit each (`pipeline-efficiency`, rule 7). Start one `implement` lane per batch row with its lane brief, in parallel: in a delegated session, or through the `implement` operation of `.github/workflows/agent-ops.yml` for lanes that need no human feedback before their PR. Labeling an issue `triage/ready-for-agent` starts that operation, which then owns the issue, so apply the label only to agent-ops lanes (by this session only under an active switch, else listed as an owner action) and never to an issue a delegated lane owns. Each lane finishes through `pr-merge`. This session coordinates: it relays conflicts between lanes and re-runs `pr-integrate` after every merge.

The batch is not a barrier. On every merge, stopped lane, or owner question, re-check blockers and footprints and start each `ready` issue that depends on neither an unmerged lane nor a pending answer (stacking per `queue-planner` where it does). An owner question names what it blocks; answer it yourself when `AGENTS.md` (User preferences) allows. Done when no startable issue is idle.

## 4. Track

Update the flow tracker issue: rewrite its body to the current state (pass number, switch state, coordinator and sessions, integration map summary, verdict counts, current batch link, owner actions), and comment the pass delta. Log it: `scripts/agents/agentctl log 'flow: pass <n> (<merged> merged, <ready> ready, <closed> closed, <owner> owner)' --issue '#<tracker>'`.

## 5. Next pass

Start the next pass as soon as a merge changes the frontier; never wait for the whole batch. Stop when a pass ends with no `ready` issue and no PR this session can advance; report the owner actions and leave the tracker with the resume condition. Headless runs stop at the same point and record it there.
