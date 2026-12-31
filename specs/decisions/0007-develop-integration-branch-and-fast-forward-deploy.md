# ADR 0007: `develop` integration branch and fast-forward release channel promotions

## Status

Accepted (explicit owner intent, 2026-11-22: #292). Amends [ADR 0003](0003-autonomous-execution-boundary.md) and [ADR 0006](0006-automated-integration-of-revertable-changes.md). Amended 2026-11-23: channels are `develop → daily → weekly → stable`. Amended by ADR 0006's 2026-12-08 amendment (#625): no label gates the queue or `Validation`; every non-draft PR validates.

Workflow files named in older drafts were consolidated on November 27, 2026 (#496) into `pull-request.yml`, `release.yml`, `agent-ops.yml`, `ops-maintenance.yml`, and `manual-tools.yml`. See [ci-workflows.md](../ci-workflows.md).

## Context

Under the first merge-gate design, every PR targeted `main`, every PR push ran expensive emulator/Playwright/build workflows, and every merged PR immediately triggered deployment. Separating integration from release channels lets contributors iterate against fast checks on `develop`, keeps expensive checks on promotions and scheduled channel runs, eliminates stale-default-branch divergence noise, and provides periodic release cadences.

Two GitHub constraints shape the design:

1. **No native merge queue on user-owned repositories**: `merge_group` requires an organization-owned repository. The custom merge gate (`merge-gate.yml` + `scripts/github/merge_gate.py`) serializes one PR at a time and merges only when the exact tested head passes every check.
2. **No merge commits and no SHA drift**: The repository disallows merge commits and squash merges (`allow_merge_commit: false`, `allow_squash_merge: false`, `allow_rebase_merge: true`). GitHub's "Rebase and merge" button rewrites commit SHAs (setting GitHub as committer), which would cause release branches and `develop` to diverge after the first promotion. Advancing release branches by **fast-forward** (`git push ... <source_sha>:refs/heads/<channel>`) preserves linear history, creates zero merge commits, and deploys the exact commit SHA validated on `develop`.

## Decision

### Branch roles

- **`develop`** (default branch): Integration branch. All feature, fix, and Dependabot PRs target `develop`.
- **`daily`**: Daily periodic release channel (`0 4 * * *` UTC), fast-forwarded from green `develop`.
- **`weekly`**: Weekly periodic release channel (`0 5 * * 1` UTC, Mondays), fast-forwarded from green `daily`.
- **`stable`**: Biweekly periodic release channel (`0 6 1,15 * *` UTC, 1st and 15th), fast-forwarded from green `weekly`. It is the final channel and the production deployment branch.

`RELEASE_TOPOLOGY=full-channels` uses all three cuts. The `two-stage` topology cuts directly from `develop` to `stable` on the stable schedule. The `single` topology uses `develop` only. A first cut can start release-branch CI on a SHA whose PR passed integration and has no failing or pending checks. Later cuts require green Validation on the source SHA.

### Cheap PR checks vs. channel checks

- **PR-time (cheap)**: `pull-request.yml` runs relational Dart tests, Playwright smoke, agent-system, docs, and dependency review on every PR targeting `develop`.
- **No duplicate `develop` push runs of those cheap checks as a merge-gate substitute**: Merging a PR into `develop` does not re-run the merge gate's PR-head cheap suite on `develop`; `merge-gate.yml` reconciles the next queued PR.
- **Channel and expensive work**: `daily` pushes run the full Dart suite with coverage and desktop and mobile Playwright. `weekly` and `stable` reuse that evidence for the same SHA when present ([ci-workflows.md](../ci-workflows.md)). Android smoke, Android integration, and Android builds do not run on channel pushes; they run on manual dispatch and on PRs (the `integration_test/` suites whenever the Dart job runs). Every non-draft PR runs smoke Validation; no label starts it.
- **`merge_gate.py`** targets `develop`, waits for green CI on the PR head, and integrates one PR at a time via rebase-merge.

### Periodic and manual fast-forward promotions (`develop -> daily -> weekly -> stable`)

- `.github/workflows/release.yml` operation `promote` runs `scripts/github/promote_release.py` on the three cron schedules above and via `workflow_dispatch` (selecting target `channel`, optional `source`, and `dry_run`).
- Each promotion step verifies the target branch is an ancestor of the source branch (never force-pushes) and blocks on any failed or pending checks. Promoting from `develop` advances into the release pipeline. Later cuts strictly require a green check rollup on that exact commit SHA before fast-forwarding `refs/heads/<target>` using the Release-Gate App (or legacy `MERGE_GATE_TOKEN`). Advancing `stable` triggers production deployment.

### Rulesets and rollback

- `develop` (`~DEFAULT_BRANCH`) requires PRs (rebase-only), linear history, no force-pushes, and green cheap checks (`Decide whether to run CI`, `Check & Test`).
- Release branches (`refs/heads/daily`, `refs/heads/weekly`, `refs/heads/stable`) enforce `deletion`, `non_fast_forward`, and `required_linear_history` with no bypass, plus a `pull_request` rule with admin bypass so the owner's promotion workflow can fast-forward them while blocking direct pushes by other actors.
- **Rollback**: Revert the offending commit via a PR to `develop`, then promote forward through the affected channels (fast-forward).

## History

- The 2026-11-22 decision named channels `nightly`, `beta`, `stable`, and `release` (renamed from `main`). The 2026-11-23 amendment superseded those names with `daily`, `weekly`, and `stable`. Channel setup can seed missing `daily` and `weekly` refs from those legacy names when those commits are in `develop` and at or ahead of any existing `stable` ref. Setup uses `develop` when a legacy seed cannot meet those conditions. It preserves and reports existing legacy branches. The channel rulesets, production environment policy, and live WIF branch binding follow the active topology.
- Expensive checks were originally gated on the `merge/auto` label. That label is retired (#625); every non-draft PR validates.

## Consequences

- Feature PRs get fast CI feedback without running 30–60 minute emulator/build jobs on intermediate pushes.
- No merge commits are ever created on `develop` or any release branch, and every channel points to an exact commit tested on `develop`.
- Promotion halts visibly if the gate token is missing or expired or if a channel ever diverges from its upstream.
- `already_tested.sh` recognizes exact-SHA successes so fast-forwarded channel pushes skip redundant work while keeping the release gate satisfied.
