# ADR 0006: Automated integration of revertable changes

## Status

Accepted (explicit owner intent, 2026-11-21: "reliable automated integration of revertable changes"; "quick feedback loop, pro-actively running the required commands locally"). Amended by [ADR 0007](0007-develop-integration-branch-and-fast-forward-deploy.md): integration targets `develop`, expensive checks are gated in the `merge/auto` queue, and `main` is updated via scheduled/manual fast-forward promotion.

## Context

Integration depended on agents cooperating: the pr-merge skill can order and merge a queue, but nothing invoked it, so finalized PRs sat `BEHIND` under the strict up-to-date rule. Pushing to find out whether CI passes made feedback slow and noisy. ADR 0003 also required asking before any default-branch write.

## Decision

### Opt-in and trusted-author gate

The `merge/auto` label means: the task's acceptance is met, review feedback is addressed, the PR is a two-way door (PR template **Door**), and the author hands the branch to the merge gate. Removing the label is the hold. Dependabot patch/minor bumps are opted in automatically unless the label was removed before; major bumps need an explicit opt-in.

Amendment (2026-11-25): `merge/auto` is also the trigger for the full `Validation` run. Human-merge PRs (`risk/security`, security paths, one-way doors) therefore carry it once finalized too. The gate still refuses to merge or update them, and the human rebases and merges.

Amendment (2026-12-08, explicit owner intent in #625, 2026-12-02: drop the merge labels and the freeze variable, and 2026-12-08: the gate is the backup integrator for owner-merge PRs): no label opts a PR in, holds it, or orders the queue. The `merge/auto`, `merge/priority` and `merge/freeze` labels and `MERGE_GATE_FREEZE` are retired, and the sections above describe the earlier label flow.

- **Opt-in and hold**: every non-draft PR from a trusted author on a same-repository branch is a candidate; converting it to draft is the hold. Every non-draft PR runs `Validation`. The queue is oldest first.
- **Integration switches decide what the gate does** (#921, ADR 0008 amendment of 2026-12-19): with `AUTO_MERGE` on, the gate merges a candidate whose head is green ([`ci-workflows.md` § Green CI](../ci-workflows.md#green-ci)), with no unresolved thread, no requested changes, and — while `AGENT_REVIEW` is on — a passing head-bound attestation at the required tier. With `AUTO_MERGE` unset or `false` it merges nothing, and the owner merges directly; that is also how to pause merging. While the ADR 0012 switch is active, an unset `AUTO_MERGE` defaults on; an explicit `AUTO_MERGE=false` still pauses.
- **Owner merge**: a PR matching a rule in [.agents/reviews/owner-merge.json](../../.agents/reviews/owner-merge.json) (`**Door:** one-way`, `**Blast Radius:** high` from a fixed `low`/`medium`/`high` vocabulary, `risk/security`, a security path, the `security-secrets`, `schema-data-model` or `dependabot-major` risk signature, or the `human` review tier) is never merged by the gate; the owner merges it directly. There is no owner-approval step, and no code path reads an `APPROVED` review. The merge path is declared when the PR is created (its body fields and touched files), with no later opt-in step. A green owner-merge PR that is only `BEHIND` is reported `ready at <sha>: the owner merges directly` (rebase-and-merge; no gate rewrite of the branch). A non-green owner-merge `BEHIND` PR is reported blocked for the owner (rebase required, not a gate update). Rules marked `lift` are the holds [ADR 0012](0012-pre-production-risk-bypass.md) lifts while its switch is active; ADR 0012 decides there.
- **Dependabot**: patch and minor bumps follow the same rules; major bumps are `owner merge`. A verified auto-heal fix opens ready for review instead of being labeled; partial agent runs stay draft (#516).
- **Gate wake-ups**: `opened` (non-draft) and `ready_for_review`, check completion, a posted review attestation, `develop` pushes and the schedule; no `labeled` trigger.

Auto-merging and Dependabot auto-opt-in apply **only to trusted authors** on same-repository branches: non-fork PRs opened by `OWNER`, `MEMBER`, or `COLLABORATOR` humans, or allowlisted bots (`dependabot[bot]`, `github-actions[bot]`, and configured `AGENT_APP_SLUG`). Fork PRs, external contributors (`NONE`, `CONTRIBUTOR`, `FIRST_TIME_CONTRIBUTOR`), and unallowlisted bots are always blocked even if `merge/auto` is applied.

### The merge gate owns integration of opted-in PRs

`.github/workflows/merge-gate.yml` runs `scripts/github/merge_gate.py` on CI completion, PR readiness (`opened` when non-draft, `ready_for_review`), `merge/auto` labeling, pushes to `main`, and a 30-minute schedule (ignoring forks). Each run reconciles the whole queue (level-triggered) and:

1. merges the oldest trusted PR whose head is green ([`ci-workflows.md` § Green CI](../ci-workflows.md#green-ci)) with no conflicts (`DIRTY` stays blocked); with no changes requested, no unresolved or truncated (`>100`) review threads, and — while `AGENT_REVIEW` is on — a passing head-bound review attestation at `>= required_tier` (`scripts/github/pr_review.py`); bound to the verified head SHA. An up-to-date head rebase-merges directly. The branch ruleset requires an up-to-date head (`strict_required_status_checks_policy`), so a green head that is `BEHIND` is rebased by the gate instead: Dependabot PRs get the native rebase command, posted as `github-actions[bot]` (`COMMANDS_TOKEN`, a push-access actor Dependabot honors — it ignores the Release-Gate App's commands), and a Dependabot PR that already refused a rebase or any other PR gets the `updatePullRequestBranch` REBASE branch update; the rebased head merges on a later run once it is green (#947), and a rebase already requested in the same run waits rather than being re-requested;
2. leaves non-green `BEHIND` PRs to their authors: a rebase is required before that head can become green-and-mergeable, but the gate does not auto-update the branch (rebase is not a fix for a red or unfinished head);
3. leaves other blocked or untrusted PRs (conflicts, failures, missing/stale/under-tiered review, draft, fork, untrusted author) to their authors, and reports them in the run summary.

One PR is in flight at a time. A green `BEHIND` merge rebases onto the live base at merge time without a new PR-head CI cycle; conflicts make GitHub refuse the rebase-merge (`DIRTY`). Checks pending for over 60 minutes stop holding the queue. The gate acts as `MERGE_GATE_TOKEN` because merges and pushes made with `GITHUB_TOKEN` trigger no workflows (push CI, Pages, release candidates).

Amendment (2026-12-08, explicit owner intent in #635, 2026-12-02: "CI is green" means every first-party workflow run has finished green; third-party and declared advisory checks never block and never count as green): step 1's "every check on its head green" is replaced by the readiness rule in [`ci-workflows.md` § Green CI](../ci-workflows.md#green-ci), which is the merge-blocking rule. Only `first-party` checks block; a pending or failed `third-party` or `advisory` check does not. The gate applies the rule with `scripts/github/checks.py` to the live head right before each merge.

### Adaptive auto-review and post-merge bisect learning

`scripts/github/pr_review.py` and the review operation of `.github/workflows/agent-ops.yml` classify each PR into an adaptive review tier (`exempt`, `fast`, `balanced`, `deep`, or `human`) aligned with `.agents/runners/router.json` and the dual-axis `code-review` skill (Standards + Spec). Prior `incident` records in `.agents/reviews/history.jsonl` matching the PR's files, areas, or risk signatures automatically escalate `required_tier` (e.g. from `fast` or `balanced` to `deep`, or from `deep` to `human`) and surface recommended static checks. When a post-merge regression occurs, `pr_review.py bisect-learn` runs a two-stage `git bisect` (`--first-parent` across merges on `main`, then across the culprit PR's feature-branch commits) and records a new `incident` entry so future changes to that area automatically receive deeper review.

### Local CI mirror before pushing

`scripts/ci/local_ci.py` runs the CI checks for the areas a branch changes, through a pre-push hook (`make hooks`). Agent-system and documentation CI call the same script; the Dart group is kept equal to `Check & Test` in `pull-request.yml` and uses CI's pinned Flutter version. Checks that need CI infrastructure (smoke, E2E, integration, rules, dependency review) remain CI-only.

Amendment (2026-11-28): the hook runs only fast, change-scoped checks, and the review attestation requirement is lifted by `SELF_MANAGED_MERGE=true` ([ADR 0008](0008-reproducible-fork-safe-setup-and-iac.md#amendment--november-28-2026-self-managed-merge-and-ci-tiers)).

Amendment (2026-12-02, explicit owner intent: "a task should be done in a small change, but a lot of small changes into one linear branch slows integration speed overall"): integration is optimized for few integrations into `develop`, not few lines per PR. A task stays one small commit; related tasks travel as commits of one PR (an integration unit) and are rebase-merged, so `develop` keeps per-task history at one serial gate cycle per unit. Rules: `pipeline-efficiency` skill, rule 7.

### Amends ADR 0003

Merges of opted-in PRs by the merge gate are autonomous. Other default-branch writes keep ADR 0003's boundary.

## Consequences

- Authors hand a non-draft pull request to the merge gate. Ordering and merging need no coordinating session. Converting the pull request to draft is the hold (the December 8, 2026 amendment; the label sentences above describe the earlier flow).
- Every merged head carries an auditable review attestation at its risk-adjusted tier, and post-merge regressions automatically harden future review requirements for affected paths.
- An author resuming work converts the pull request to draft and fetches, since the gate may have rebased the branch.
- Integration halts visibly (failed gate runs) when `MERGE_GATE_TOKEN` is missing or expired.
- Merges of application code start the existing release-candidate pipeline, as owner-configured; a revert produces a new candidate.
