# ADR 0012: Pre-production risk bypass

## Status

Accepted (explicit owner intent, 2026-12-02: "the goal is to avoid manual input, and since the app isn't in prod this should be fine with a global tmp bypass risks"; "in the future nearly all is automated, and the planned risks with high blast radius are manual"). Temporarily amends [ADR 0003](0003-autonomous-execution-boundary.md) and [ADR 0006](0006-automated-integration-of-revertable-changes.md).

## Context

The integration flow stalls on human-merge PRs (`risk/security`, security paths, one-way doors) and on stop-and-ask actions, although FoodSavr has no production users: a bad merge costs a revert, not customer harm. Waiting on the owner is the bottleneck.

## Decision

### Switch

The bypass is **active** while the repository variable `RISK_BYPASS_UNTIL` holds an ISO date (`YYYY-MM-DD`) that is today or later (`gh variable get RISK_BYPASS_UNTIL`). Unset, unreadable, or past means inactive, and ADR 0003 and ADR 0006 apply unchanged. The bypass ends at the earlier of that date and the first production release.

### What it lifts

While active, agents act without owner approval on:

- merging human-merge PRs (`risk/security`, security paths, one-way doors) once every other merge-gate requirement holds on the current head; the integrating agent merges them with `gh pr merge --rebase --match-head-commit <sha>`. `scripts/github/merge_gate.py` does not read the switch and still refuses these PRs, so the bypass takes effect only through agents running `pr-integrate` and `integration-flow`; teaching the gate the switch is a separate change;
- triage states the owner would otherwise set (`triage/ready-for-agent`) when the issue passes validation;
- non-production deployments, migrations, and rules deployments to test environments.

### What stays manual

The bypass never covers:

- secret values, credentials, and rotation outside a leak (`AGENTS.md`, Secrets) and every step under `scripts/human/`;
- production deployments, release promotion to `main`, customer-visible notifications, paid jobs, and load tests;
- deleting branches the rulesets protect or the history branches (#622), and force-pushes to branches another session owns;
- new spec concepts (ADR 0002).

Every bypassed action is logged with `scripts/agents/agentctl log 'bypass: <requirement skipped>' --pr '#N'` (or `--issue`), so the owner can audit the window afterwards.

## Consequences

- The integration flow (`integration-flow`, `pr-integrate`) runs without owner input while the switch is set.
- After the window, the target state is near-full automation where only planned high-blast-radius risks stay manual; that boundary is a later ADR.
- Setting or clearing `RISK_BYPASS_UNTIL` is the only toggle, so ending the window is one command.
