# ADR 0012: Pre-production risk bypass

## Status

Accepted (explicit owner intent, 2026-12-02: "the goal is to avoid manual input, and since the app isn't in prod this should be fine with a global tmp bypass risks"; "in the future nearly all is automated, and the planned risks with high blast radius are manual"). Temporarily amends [ADR 0003](0003-autonomous-execution-boundary.md) and [ADR 0006](0006-automated-integration-of-revertable-changes.md).

## Context

The integration flow stalls on human-merge PRs (`risk/security`, security paths, one-way doors) and on stop-and-ask actions, although FoodSavr has no production users: a bad merge costs a revert, not customer harm. Waiting on the owner is the bottleneck.

## Decision

### Switch

The bypass is **active** while the repository variable `RISK_BYPASS` holds `<severity>;<YYYY-MM-DD>` (`gh variable get RISK_BYPASS`) with a severity of `low`, `medium`, `high` or `all` (case-insensitive) and a date of today or later. Unset, unreadable, malformed, or past means inactive, and ADR 0003 and ADR 0006 apply unchanged. The bypass ends at the earlier of that date and the first production release.

### What it lifts

While active, agents act without owner approval on:

- merging human-merge PRs once every other merge-gate requirement holds on the current head; the merge gate merges them like any `merge/auto` PR (see Gate below);
- triage states the owner would otherwise set (`triage/ready-for-agent`) when the issue passes validation;
- non-production deployments, migrations, and rules deployments to test environments.

The named severity is a blast-radius ceiling over what the bypass accepts (#949): every owner-merge hold (the rules in `.agents/reviews/owner-merge.json` and the gate's kept structural holds) carries an estimated blast-radius severity, and the bypass lifts every hold at or below the named level. `low` lifts only low risks (a Dependabot major bump), `medium` adds the medium risks (one-way doors pre-production, `risk/security`, the security paths), `high` adds the high risks (declared high blast radius, secrets-adjacent signatures, schema and data-model changes, the human review tier), and `all` accepts everything, including the kept holds below.

### What stays manual

The bypass never covers:

- secret values, credentials, and rotation outside a leak (`AGENTS.md`, Secrets) and every step under `scripts/human/`;
- production deployments, release promotion to `main`, customer-visible notifications, paid jobs, and load tests;
- deleting branches the rulesets protect or the history branches (#622), and force-pushes to branches another session owns;
- new spec concepts (ADR 0002).

Record the bypassed requirement in the affected PR or issue for audit.

### Gate

`scripts/github/merge_gate.py` reads the switch (#645) from its `RISK_BYPASS` environment variable, else the repository variable; a failed read counts as inactive. While active, the holds at or below the named severity no longer block a ready PR the gate would merge, through the merge train, rebase, and validation ordering like any other PR. The interaction with the integration switches (#921) is explicit: an active switch defaults an unset `AUTO_MERGE` to on (so an inactive `AUTO_MERGE` variable never silently neutralizes the bypass), an explicit `AUTO_MERGE=false` is the emergency pause that survives the bypass and is flagged by the gate and `agentctl status`, and with `AGENT_REVIEW` off the gate merges a lifted PR without an agent-review attestation. The gate keeps a lifted hold while the PR also touches what stays manual: secrets (`scripts/secrets/`, `scripts/human/`, `.env` files), production and release promotion (`.github/workflows/release.yml`, `infra/terraform/gcp/`), branch protection (`infra/terraform/github/`, `.agents/github/default-branch-ruleset.json`), a file added under `specs/`, `schemas/`, `registries/`, or `contracts/` (new spec concept), or a file list too long to inspect. These kept holds lift only at the `all` ceiling (#949). A PR with no lifted hold is unaffected.

Amendment (2026-12-08, #625, [ADR 0006](0006-automated-integration-of-revertable-changes.md) amendment of the same date): the lifted holds are the owner-merge rules marked `lift` in [.agents/reviews/owner-merge.json](../../.agents/reviews/owner-merge.json) (one-way door, `risk/security`, security paths); the rules #625 adds (high blast radius, the `security-secrets`, `schema-data-model` and `dependabot-major` signatures, the `human` review tier) are marked `keep` and are not lifted. A lifted PR is merged like any other ready PR: with `AGENT_REVIEW` on its required tier still applies, and the `human` tier is `owner merge`; the gate never merges an owner-merge PR whose `human` tier or `keep`-marked rules hold, so those merges stay with the owner.

Amendment (2026-12-19, #921, [ADR 0008](0008-reproducible-fork-safe-setup-and-iac.md) amendment of the same date): the review-mode terms above ("auto"/"manual review mode") are retired with the `AUTO_REVIEW` switch they described; see the Gate paragraph for the `AUTO_MERGE` / `AGENT_REVIEW` interaction.

Amendment (2026-12-19, #949): the switch becomes `RISK_BYPASS=<severity>;<until-date>` and the lift/keep marking retires. Each hold carries an estimated blast-radius severity instead, and the named severity is the ceiling of what the bypass accepts; `all` accepts everything and the gate merges it. The grading preserves the live posture at the migration value `medium;2027-03-02`: the previously lifted holds (one-way door pre-production, `risk/security`, security paths) sit at `medium`, the #625 keep-marked rules (high blast radius, `security-secrets`, `schema-data-model`, `dependabot-major`, `human` tier) at `high`, and the gate's kept structural holds (secrets, production, protected branches, new spec concepts, truncated file list) lift only at `all`. The severity of a hold is owner data in `.agents/reviews/owner-merge.json` and the gate code; the owner re-grades it there.

Every bypassed merge prints a `merge-gate-risk-bypass` event line (PR, head, merge commit, skipped holds, expiry) in the gate run and posts it on the PR as a comment naming the skipped holds, with the same event as a JSON marker. The repository ledger is frozen (#665), so that comment is the durable audit record. A failed audit comment fails the gate run.

## Consequences

- The integration flow (`integration-flow`, `pr-integrate`) runs without owner input while the switch is set; human-merge PRs reach `develop` through the merge gate, not agent-run merges.
- After the window, the target state is near-full automation where only planned high-blast-radius risks stay manual; that boundary is a later ADR.
- Setting or clearing `RISK_BYPASS` is the only toggle, so ending the window or changing the accepted severity is one command (`make risk-bypass`).
