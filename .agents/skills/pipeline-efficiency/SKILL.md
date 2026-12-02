---
name: pipeline-efficiency
description: Keep CI green and fast across local verification, develop integration, and release promotion. Use before pushing or opening a PR, when auditing CI failures or runner waste, when designing or trimming GitHub Actions workflows, or when sequencing rebases in a linear-history queue.
metadata:
  audience: agent
  chain: "pr-merge"
---

# Pipeline efficiency

Keep local checks fast and targeted, path-gate every check so a PR runs only what its change can break, keep full suites, release builds and publishes on promotion, and isolate repo-wide CI outages before amplifying them across a queue. `develop` PRs run relational Dart tests and Playwright smoke; the nightly `daily` run is the first full desktop and mobile E2E check (ADR 0008).

## 1. Local-first preflight

Run targeted checks while working; PR CI is the verification. Install `.githooks/` once per clone with `make hooks`: the pre-push hook runs `check_pr_base.py` and `local_ci.py --pre-push` (clean tree and fast change-scoped static checks; no build_runner, full analyze, docs build or test suites).

1. Verify the branch is current on `origin/develop`:
   ```sh
   python3 scripts/ci/check_pr_base.py
   ```
2. Run the tests your change affects (omit `--run` to list them; pass paths to narrow):
   ```sh
   python3 scripts/ci/relevant_tests.py --run
   ```
   Dart tests need generated code (`make build`); Playwright needs a served web build and the Firebase Emulators.
3. For a broad change, or to reproduce a red CI suite, run the changed-area CI mirror, `python3 scripts/ci/local_ci.py` (groups `agents`, `docs`, `dart`, `release`, `infra`, `workflows`; one with `--group <name>`). Run separately what neither covers:
   - **`firestore.rules` or `firestore-rules/**`**: start the Firestore emulator and run `npm --prefix firestore-rules test`.
   - **Traceability**: confirm every commit carries an `Agent-Session:` trailer (`scripts/agents/agentctl check-pr --base origin/develop --head HEAD`).
   - **Runner environment**: CI sets `GITHUB_REPOSITORY`; when a suite reads it, run it once with `GITHUB_REPOSITORY=example/test-repo` so local settings do not mask a failure.
4. Before setting a secret from a local file via `scripts/secrets/rotate.py`, validate the source locally (for example, a valid PEM header and structure for GitHub App private keys). `lib/firebase_options.dart` is tracked in git, not synced to a secret.

Done when the pre-push checks and the affected tests exit 0 on a clean tree. `make check` before a Dart commit still applies (project instructions).

## 2. Circuit-break repo-wide outages

Before pushing a batch, adding `merge/auto` across open PRs, or triggering bulk reruns, inspect recent workflow health:

```sh
gh run list --limit 10 --json name,conclusion,event,createdAt,headBranch
```

When two or more unrelated PRs fail on the same infrastructure step (for example `Invalid keyData` minting an App token, corrupt Firebase client options, or an upstream CLI installer flag change):

1. Hold bulk reruns and leave queued PRs untouched.
2. Fix or escalate the single root cause.
3. Re-run **one canary PR** and verify the failing step turns green before waking the rest of the queue.

Done when shared CI prerequisites are verified green on one canary PR before queueing other PRs.

## 3. Tier checks by branch boundary

Place each check in the earliest, cheapest tier that still enforces its safety property; the tiers and what runs in each are in [specs/ci-workflows.md](../../../specs/ci-workflows.md).

When authoring or tightening `.github/workflows/*.yml`:

- **Align path filters across all three layers**: `scripts/ci/local_ci.py` `GROUPS`/`CI_FILTERS`/`RELEASE_FILTERS` (the workflows decide through `--ci-filters`/`--release-filters`), `release.yml` `on.push.paths`, and `scripts/ci/already_tested.sh` pathspecs; `test_local_ci.py` checks them.
- **Share suites through the reusable workflows**: change Dart steps in `_reusable-dart-checks.yml` and web or rules steps in `_reusable-web-playwright.yml`. Required check names stay in `pull-request.yml`, because a called job reports as `<caller> / <job>`; job names that encode the suite (`Full Dart suite`, `Web full E2E`) are reuse evidence.
- **Keep non-app edits out of Flutter/Android jobs**: Python-only `scripts/ci/*.py` and `scripts/release/**` changes belong in Python/Node unit checks, not `flutter build apk` or KVM Android Emulator runs.
- **Keep append-only event logs out of heavy suites**: `.agents/events/**` records are checked by `check_logs.py` in the `Decide whether to run CI` preflight, not the full 300+ test `Agent system validation` suite on unrelated UI/docs PRs.
- **Trim workflow fan-out**: add a PR check as a job of `pull-request.yml`, never as a new `pull_request` workflow, so one run carries every PR check and `merge-gate.yml` keeps a single `workflow_run` subscription (`Pull Request`); trigger the `labels` job of `ops-maintenance.yml` on `[opened, edited, ready_for_review, converted_to_draft]` rather than every `synchronize`.
- **Reuse per suite, not per run**: `pull-request.yml` holds several suites, so `already_tested.sh` calls name the suite's jobs (`--require-job`, `--substantive-job`, `--pr-reuse-jobs`); a run's overall conclusion never proves a suite passed.
- **Fail loudly on misconfiguration, degrade cleanly on optional providers**: enabled deploys with missing config fail instead of skipping green; optional review tiers with no available provider cap or skip instead of posting `blocked`.

Done when every workflow trigger and path filter matches its tier and mirrors `local_ci.py` and `already_tested.sh`.

## 4. Low-churn queue and rebase discipline

Under `develop`'s linear-history and strict up-to-date ruleset, eager rebases multiply CI load quadratically (`O(N^2)`). Coordinate with the `pr-merge` skill and `queue-planner` skill:

1. **Batch locally**: group fixes and formatting into one clean push instead of dribbling fixups that cancel in-flight runs.
2. **Let the gate rebase opted-in PRs** (ADR 0006). Rebase manually only branches without `merge/auto` and human-merge PRs, and then only the next one in the queue.
3. **Protect in-flight Validation**: avoid rebasing or pushing a PR while its Validation run is in progress (unless fixing a known failure); cancelling mid-run wastes runner minutes and prevents `already_tested.sh` from reusing a green previous head.
4. **Order low-blast-radius PRs first**: among independent ready PRs, land docs/agent/script PRs before app PRs so `already_tested.sh` skips re-running Dart and Validation on subsequent app PRs when nothing in their scope changed.
5. **Opt in once, when finalized**: adding `merge/auto` at creation or mid-review causes open-then-label cancellation races.
6. **Stack only on true diff dependencies**: cap stack depth at 1; independent work targets `develop`.
7. **Small commits, few integrations**: every integration into `develop` is serial (rebase, CI, merge), so the number of PRs, not their size, sets the queue's speed. Keep each task one small, self-contained commit, and carry related tasks as several commits of one **integration unit** (one branch, one PR, rebase-merged so each commit stays on `develop`). A unit's tasks share one area, one door, and one review tier; its diff stays within one review context (no `diff-truncated`), and one failing task is dropped from the unit rather than holding it. Unrelated or risky work stays its own unit.

Done when each PR runs at most one CI pass per real code change and one rebase at merge time, and no two open PRs could have been one integration unit.

## 5. Audit recent integrations

When asked to diagnose red CI runs, runner-minute burn, cancellation waste, or integration throughput, read [CI pipeline audit](references/ci-audit.md) and run its measurement loop.
