# ADR 0006: Automated integration of revertable changes

## Status

Accepted (explicit owner intent, 2026-11-21: "reliable automated integration of revertable changes"; "quick feedback loop, pro-actively running the required commands locally"). Amended by [ADR 0007](0007-develop-integration-branch-and-fast-forward-deploy.md): integration targets `develop`; `stable` is updated via scheduled or manual fast-forward promotion. Label-free since 2026-12-08 (#625). Integration switches are `AUTO_MERGE` and `AGENT_REVIEW` (ADR 0008 amendment of 2026-12-19, #921).

## Context

Integration depended on agents cooperating: the pr-merge skill can order and merge a queue, but nothing invoked it, so finalized PRs sat `BEHIND` under the strict up-to-date rule. Pushing to find out whether CI passes made feedback slow and noisy. ADR 0003 also required asking before any default-branch write.

## Decision

### Label-free trusted-author gate

No label opts a PR in, holds it, or orders the queue. Every non-draft PR from a trusted author on a same-repository branch is a candidate. Converting it to draft is the hold. Every non-draft PR runs `Validation`. The queue is oldest first.

- **Integration switches** (#921, ADR 0008 amendment of 2026-12-19): with `AUTO_MERGE` on, the gate merges a candidate whose head is green ([`ci-workflows.md` § Green CI](../ci-workflows.md#green-ci)), with no unresolved thread, no requested changes, and — while `AGENT_REVIEW` is on — a passing head-bound attestation at the required tier. With `AUTO_MERGE` unset or `false` it merges nothing, and the owner merges directly; that is also how to pause merging. While the ADR 0012 switch is active, an unset `AUTO_MERGE` defaults on; an explicit `AUTO_MERGE=false` still pauses.
- **Owner merge**: a PR matching a rule in [.agents/reviews/owner-merge.json](../../.agents/reviews/owner-merge.json) (`**Door:** one-way`, `**Blast Radius:** high` from a fixed `low`/`medium`/`high` vocabulary, `risk/security`, a security path, the `security-secrets`, `schema-data-model` or `dependabot-major` risk signature, or the `human` review tier) is never merged by the gate; the owner merges it directly. There is no owner-approval step, and no code path reads an `APPROVED` review. The merge path is declared when the PR is created (its body fields and touched files), with no later opt-in step. A green owner-merge PR that is only `BEHIND` is reported `ready at <sha>: the owner merges directly` (rebase-and-merge; no gate rewrite of the branch). A non-green owner-merge `BEHIND` PR is reported blocked for the owner (rebase required, not a gate update). Rules marked `lift` are the holds [ADR 0012](0012-pre-production-risk-bypass.md) lifts while its switch is active; ADR 0012 decides there.
- **Dependabot**: patch and minor bumps follow the same rules; major bumps are `owner merge`. A verified auto-heal fix opens ready for review; partial agent runs stay draft (#516).
- **Gate wake-ups**: `opened` (non-draft) and `ready_for_review`, check completion, a posted review attestation, `develop` pushes and the schedule. There is no `labeled` trigger.

Trusted authors on same-repository branches only: non-fork PRs opened by `OWNER`, `MEMBER`, or `COLLABORATOR` humans, or allowlisted bots (`dependabot[bot]`, `github-actions[bot]`, and configured `AGENT_APP_SLUG`). Fork PRs, external contributors (`NONE`, `CONTRIBUTOR`, `FIRST_TIME_CONTRIBUTOR`), and unallowlisted bots are always blocked.

### The merge gate owns integration of eligible PRs

`.github/workflows/merge-gate.yml` runs `scripts/github/merge_gate.py` on CI completion, PR readiness (`opened` when non-draft, `ready_for_review`), pushes to `develop`, and a 30-minute schedule (ignoring forks). Each run reconciles the whole queue (level-triggered) and:

1. merges the oldest trusted PR whose head is green ([`ci-workflows.md` § Green CI](../ci-workflows.md#green-ci)) with no conflicts (`DIRTY` stays blocked); with no changes requested, no unresolved or truncated (`>100`) review threads, and — while `AGENT_REVIEW` is on — a passing head-bound review attestation at `>= required_tier` (`scripts/github/pr_review.py`); bound to the verified head SHA. An up-to-date head rebase-merges directly. The branch ruleset requires an up-to-date head (`strict_required_status_checks_policy`), so a green head that is `BEHIND` is rebased by the gate instead: Dependabot PRs get the native rebase command, posted as `github-actions[bot]` (`COMMANDS_TOKEN`, a push-access actor Dependabot honors — it ignores the Release-Gate App's commands), and a Dependabot PR that already refused a rebase or any other PR gets the `updatePullRequestBranch` REBASE branch update; the rebased head merges on a later run once it is green (#947), and a rebase already requested in the same run waits rather than being re-requested;
2. leaves non-green `BEHIND` PRs to their authors: a rebase is required before that head can become green-and-mergeable, but the gate does not auto-update the branch (rebase is not a fix for a red or unfinished head);
3. leaves other blocked or untrusted PRs (conflicts, failures, missing/stale/under-tiered review, draft, fork, untrusted author) to their authors, and reports them in the run summary.

One PR is in flight at a time. A green `BEHIND` merge rebases onto the live base at merge time without a new PR-head CI cycle; conflicts make GitHub refuse the rebase-merge (`DIRTY`). Checks pending for over 60 minutes stop holding the queue. The gate acts as `MERGE_GATE_TOKEN` because merges and pushes made with `GITHUB_TOKEN` trigger no workflows (push CI, Pages, release candidates).

"CI is green" means the readiness rule in [`ci-workflows.md` § Green CI](../ci-workflows.md#green-ci). Only `first-party` checks block; a pending or failed `third-party` or `advisory` check does not. The gate applies the rule with `scripts/github/checks.py` to the live head right before each merge (owner intent in #635, 2026-12-02).

### Adaptive auto-review and post-merge bisect learning

`scripts/github/pr_review.py` and the review operation of `.github/workflows/agent-ops.yml` classify each PR into an adaptive review tier (`exempt`, `fast`, `balanced`, `deep`, or `human`) aligned with `.agents/runners/router.json` and the dual-axis `code-review` skill (Standards + Spec). Prior `incident` records in `.agents/reviews/history.jsonl` matching the PR's files, areas, or risk signatures automatically escalate `required_tier` (e.g. from `fast` or `balanced` to `deep`, or from `deep` to `human`) and surface recommended static checks. When a post-merge regression occurs, `pr_review.py bisect-learn` runs a two-stage `git bisect` (`--first-parent` across merges on `develop`, then across the culprit PR's feature-branch commits) and records a new `incident` entry so future changes to that area automatically receive deeper review.

### Local CI mirror before pushing

`scripts/ci/local_ci.py` runs the CI checks for the areas a branch changes, through a pre-push hook (`make hooks`). Agent-system and documentation CI call the same script; the Dart group is kept equal to `Check & Test` in `pull-request.yml` and uses CI's pinned Flutter version. Checks that need CI infrastructure (smoke, E2E, integration, rules, dependency review) remain CI-only.

The hook runs only fast, change-scoped checks. Integration is optimized for few integrations into `develop`, not few lines per PR. A task stays one small commit; related tasks travel as commits of one PR (an integration unit) and are rebase-merged, so `develop` keeps per-task history at one serial gate cycle per unit. Rules: `pipeline-efficiency` skill, rule 7.

### Amends ADR 0003

Merges of eligible PRs by the merge gate are autonomous. Other default-branch writes keep ADR 0003's boundary.

## History

- Until 2026-12-08, `merge/auto` opted a PR into the gate and (from 2026-11-25) started full `Validation`. `merge/priority`, `merge/freeze`, and `MERGE_GATE_FREEZE` ordered or paused the queue. Those labels and the freeze variable are retired (#625). Draft vs ready is the hold.
- Early drafts of this ADR named `main` as the integration target and listed a `labeled` wake-up; integration is `develop` (ADR 0007).

## Consequences

- Authors hand a non-draft pull request to the merge gate. Ordering and merging need no coordinating session. Converting the pull request to draft is the hold.
- Every merged head carries an auditable review attestation at its risk-adjusted tier while `AGENT_REVIEW` is on, and post-merge regressions automatically harden future review requirements for affected paths.
- An author resuming work converts the pull request to draft and fetches, since the gate may have rebased the branch.
- Integration halts visibly (failed gate runs) when `MERGE_GATE_TOKEN` is missing or expired.
- Merges of application code start the existing release-candidate pipeline, as owner-configured; a revert produces a new candidate.
