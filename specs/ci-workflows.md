# CI & Workflows

Nine workflows in `.github/workflows/` cover every trigger (#496, #1209, #1219); `pull-request.yml` calls two reusable (`workflow_call`) workflows, `_reusable-dart-checks.yml` and `_reusable-web-playwright.yml`, which have no triggers of their own. Each multi-operation workflow gates every job on its own event and operation, so one event boots only the jobs it needs.

- `pull-request.yml` (`Pull Request`) — PR verification for PRs to `develop` (`opened`, `synchronize`, `reopened`, `ready_for_review`, `edited`), pushes to `daily`/`weekly`/`stable` and `merge-train/**`, the weekly agent-system schedule, and `workflow_dispatch` (`operation`: `all`, `checks`, `validation`). Its stages:
  - Stage 1, `Decide whether to run CI` (required check): posts the `Validation result` hold, then preflight (`scripts/ci/check_pr_base.py`, `agentctl check-pr` from the base branch's checkout so a PR cannot weaken the checker (#277), and `scripts/agents/check_logs.py`, and dependency review when dependency manifests change), then every suite decision. A failed preflight fails this required check, so the suites it skips never count as passing.
  - Stage 2, path-gated suites: `Check & Test` (required: the verdict of `Dart checks`, which calls `_reusable-dart-checks.yml` for format, analyze, localization, shape sync, the DI composition-root and domain-boundary checks (`check_di_roots.dart`, `check_domain_imports.dart`), and unit tests with `flutter test` and `packages/core` tests through `scripts/ci/run_tests.dart`, collecting coverage only when `upload_coverage` is enabled; a called job reports as `<caller> / <job>`, so the verdict job keeps the ruleset's check name and runs with `always()` so a canceled or failed suite never leaves it skipped), `Check release scripts`, `Agent system validation` (excluding `.agents/events/**`), `Build documentation`, `Validate manifests and test levels CLI` (ADR 0005), and `Integration BFF (Go)` (`bff` filter). The decisions come from `scripts/ci/local_ci.py --ci-filters`, the same group paths `./foodsavr check` uses locally, so CI and the local mirror cannot select different suites.
  - Stage 3, Validation: `Detect changed areas` (the merge-queue check), `Web validation` (`_reusable-web-playwright.yml`: Playwright, and the non-fork `Firestore security rules`), `Android smoke test` (pinned to `ubuntu-24.04`), and `Validation status (result)`. On PRs it starts automatically on every non-draft PR (including when a draft turns ready), so only drafts hold, and no label is read (#625); the switches (`AUTO_MERGE`, `AGENT_REVIEW`) never change this (#594, #921). It runs on every push; `develop` pushes do not re-validate (ADR 0007). `Android smoke test` runs on `workflow_dispatch` (`./foodsavr pr validate`), non-draft PRs, and speculative `merge-train/**` pushes whenever the dedicated `android` filter matches (excluding test-only, widget-spec, and CLI/deploy-only edits, narrowed by `scripts/ci/dep_impact.py` for Dependabot bumps, and reused across unchanged synchronizes and green merge-train trees via `scripts/ci/already_tested.sh`); `Validation result` fails when it fails and succeeds when it is skipped.
- Suite tiers:

  | Trigger | Dart (`Dart checks / …`) | Web (`Web validation / …`) |
  |---|---|---|
  | `develop` PR, `merge-train/**` push | `Relational Dart suite` (ADR 0002), no coverage upload | `Web smoke test`: `smoke` project, path-gated (narrowed by `scripts/ci/dep_impact.py` for Dependabot bumps) |
  | `daily` push (nightly) | `Full Dart suite` with coverage, whatever the push touched | `Web full E2E`: `smoke`, `chromium` (desktop) and `mobile-chrome` (Pixel 7) projects, whatever the push touched |
  | `weekly`, `stable` push | path-gated; reused from a `Full Dart suite` push run of the same SHA, else run | path-gated; reused from a `Web full E2E` push run of the same SHA, else run |
  | `workflow_dispatch` | `Full Dart suite` (`operation`: `all`, `checks`) | `Web full E2E` (`operation`: `all`, `validation`) |

  The nightly run is the `daily` promotion itself: `release.yml` pushes `daily` with the Release-Gate App token, which triggers `pull-request.yml`. A night without new `develop` commits pushes nothing. `two-stage` and `single` topologies have no nightly run; `stable` runs the full suites when no evidence exists, and `single` relies on dispatch. On every `daily` push, a final `Daily CI triage alert` job (`scripts/github/daily_ci_alert.py`, `issues: write`, `pull-requests: read`, `actions: write`, `--soft-fail` on transient API errors) opens or comments on a single deduplicated `<!-- daily-ci-failure -->` issue (`type/bug`, `area/ci`) when `Check & Test` or `Validation` fails, and comments and closes it automatically once `daily` passes cleanly. Issue matching checks both the alert title prefix and a first-line `<!-- daily-ci-failure -->` marker so issues that merely quote the marker are never matched or closed. Each failure carries a single `<!-- healing-fingerprint:... -->` comment; when `AUTO_HEAL_ENABLED` is `true`, `daily_ci_alert.py` dispatches `agent-ops.yml` (`operation: implement`) through the shared `scripts/github/healing_dispatch.py` helper with fingerprint deduplication, suppression while a matching repair PR is open, a maximum of two attempts per fingerprint, and an exhaustion comment once the cap is reached (#595).
- `Validation result` is a commit status (statuses API, `scripts/ci/validation_status.py`), not a check run, because GitHub counts a skipped required check run as passing: `pending` ("Mark ready for review to run Validation") on PR opened/synchronize/reopened of a draft; `pending` ("Validation running") when a validating run starts; then `success` or `failure` from a final job that needs every validation job (path-skipped jobs count as success; a failed or skipped `gate` or `changes` job is a failure, including a failed preflight on a run that would have validated). Edits and canceled runs post nothing, so a real result is never overwritten. Fork PRs cannot post (read-only token) and log a notice.
- `ready_for_review` cancels an in-progress draft check run on the same PR (#1168) so Validation starts immediately without queueing behind the draft run; `edited` events wait for a running run instead so title/body edits never cancel a running validation. Each suite then skips only when another run on this head already passed it (`scripts/ci/head_jobs.py`), so a newer skipped check run never hides an older failure of a required check. An edit or `ready_for_review` event skips Validation only when a terminal `Validation passed` or `Validation failed` status already exists on that head.
- Duplicate-run avoidance (`scripts/ci/already_tested.sh`): because one workflow holds several suites, reuse is decided per suite, never by the run's conclusion. `--require-job` names the job that must have succeeded, `--substantive-job` the jobs that count as executed work, and `--pr-reuse-jobs` the jobs a previous head's run must have finished green or skipped. On a PR synchronize, `Check & Test` is reused when `Decide whether to run CI` and `Check & Test` succeeded or were skipped on the previous head and nothing in the `dart` scope changed; Validation evaluates `--target` scopes (`web`, `rules`, `android`) independently against a prior green `Validation status (result)` and reuses green speculative `merge-train/pr-<N>` trees across all three targets. On `merge-train/**` pushes, `Check & Test` is skipped when the exact SHA or the merged PR head's tree already has a successful `Check & Test`. On `weekly` and `stable` pushes only full evidence counts (`--push-only-reuse` on the same SHA, requiring `Full Dart suite` or `Web full E2E`), so a smoke or relational run never stands in for the nightly suites; `daily` never reuses them. Content runs and `ready_for_review` cancel the previous run of the same PR; `edited` runs wait, and Dependabot runs are not canceled by their own rebases. The merge gate evaluates only the latest executed run per check (by workflow and check name), ignoring superseded runs, newer skipped duplicates, and CANCELED runs that a newer run of the same workflow on the head supersedes (`scripts/github/checks.py`; promotion applies the same evaluation).
- `merge-gate.yml` (`Merge gate`) — integrates ready (non-draft) PRs from trusted authors on same-repository branches into `develop` one at a time, oldest first; no label opts a PR in, and converting it to draft holds it (#625). With `AUTO_MERGE` off it merges nothing and reports each ready PR as `paused`, so switching it off is how to pause merging; with `AUTO_MERGE` on it merges a green candidate — requiring a head-bound review attestation at the required tier only while `AGENT_REVIEW` is on — with no unresolved review thread and no requested changes. An unset `AUTO_MERGE` defaults on while the ADR 0012 switch is active, so an explicit `AUTO_MERGE=false` is the emergency pause; the gate flags that mismatch. A PR matching an owner-merge rule ([.agents/reviews/owner-merge.json](../.agents/reviews/owner-merge.json), read by `scripts/github/pr_review.py`: `**Door:** one-way`, `**Blast Radius:** high`, `risk/security`, a security path, the `security-secrets`, `schema-data-model` or `dependabot-major` signature, or the `human` review tier) is reported as `owner merge` and never merged by the gate; as the backup integrator it reports a green `BEHIND` owner-merge PR as `ready at <sha>: the owner merges directly` (no update-branch first), and otherwise names the remaining blocker (a non-green `BEHIND` stays with the owner: rebase required, not a gate update). While the ADR 0012 switch is active, the rules marked `lift` (one-way door, `risk/security`, security paths) do not hold unless a kept hold applies ([ADR 0012](decisions/0012-pre-production-risk-bypass.md#gate)). It waits for `Detect changed areas` and active adaptive reviews, refuses a PR whose body carries the `<!-- agent-run: incomplete -->` marker (#516), prints both switches in its summary, names a review skipped for quota at the head apart from a stale one, re-dispatches the adaptive review on a later gate or scheduled run once usage shows headroom or a fallback provider remains on the route, and merges via `--rebase` when every blocking head check is green ([Green CI](#green-ci)): an up-to-date head rebase-merges directly, and a green `BEHIND` head is rebased by the gate first — Dependabot PRs get the native rebase command posted as `github-actions[bot]` (`COMMANDS_TOKEN`, a push-access actor Dependabot honors, unlike the Release-Gate App), while a Dependabot PR that already refused a rebase and every other PR get the `updatePullRequestBranch` REBASE branch update — and the rebased head merges on a later run once it is green, because the branch ruleset requires an up-to-date head and GitHub refuses an API rebase-merge of a stale one (#947); a rebase already requested in the same run waits instead of being re-requested. A non-green `BEHIND` PR is left to its author: rebase is required before it can merge, but the gate does not auto-update the branch (rebase is not a fix for a red or unfinished head). It listens to successful `pull_request` completions of `Pull Request` only (one wake-up per PR update instead of six), plus `pull_request_target` `opened` (non-draft) and `ready_for_review` events, `develop` pushes, a 30-minute schedule, and dispatch; the review dispatches it when an attestation for a non-draft PR is posted. It validates the `RELEASE_GATE_APP_PRIVATE_KEY` PEM header before minting a token and runs as the Release-Gate App (or legacy `MERGE_GATE_TOKEN`) (ADR 0006, ADR 0007). It has no concurrency group: canceled queued runs would mark `develop` red, so the script serializes instead.
- `release.yml` (`Release`) — promotion and delivery, with job dependencies instead of `workflow_run` chains:
  - `promote` (schedule or dispatch): fast-forward promotion along the linear release pipeline (`develop` -> `daily` at `0 4 * * *` UTC, `daily` -> `weekly` on Mondays at `0 5 * * 1` UTC, `weekly` -> `stable` on the 1st and 15th at `0 6 1,15 * *` UTC) via `scripts/github/promote_release.py` using the Release-Gate App (or legacy `MERGE_GATE_TOKEN`), validating the PEM header before minting, without creating merge commits (ADR 0007). The script fetches only the branches each step needs; a missing channel branch is never created (an owner action): scheduled runs report and skip missing branches, and manual runs fail. A target at or ahead of the source is a no-op. Divergent histories block the promotion. A missing gate token fails scheduled runs too when the topology is not `single` (no silent green); `./foodsavr deploy promote --apply` is the manual bypass.
  - `build-web` on pushes to `daily`/`weekly`/`stable` that touch web paths, or dispatch; `build-android` on dispatch only (`./foodsavr deploy build-remote --platform android`). Both share `.github/actions/setup-flutter-app`.
  - `Evaluate release gate` (`scripts/release/release_gate.cjs`) runs on `daily`, `weekly`, and `stable` pushes (when Hosting is ready or, on `stable`, when `web_build` runs) and waits for the `Pull Request` push run of the same commit to succeed — its Check & Test and Validation jobs are the release prerequisites; agent validation is a develop-PR and weekly-schedule check and stays off stable pushes. It gates `hosting-deploy` on `daily`, `weekly`, and `stable` pushes (while `develop` pushes and manual dispatches skip the gate to stay fast), and on `stable` pushes `Release Web candidate` republishes this run's `web-build` artifact as `release-web-candidate` after both `build-web` and `release-gate` succeed (#145).
  - `hosting` (see [Firebase Hosting](#firebase-hosting)) with an environment-scoped post-deploy web probe (`.github/actions/web-probe`).
  - `docs-publish` on `develop` pushes that touch published documentation paths, or dispatch ([ADR 0016](decisions/0016-documentation-publishing-strategy.md)): the strict MkDocs build, local navigation/asset validation, the `mkdocs.yml` nav completeness check, then GitHub Pages publishing of the curated Project & Spec Portal (vision page, canonical spec and ADRs, contributor guides, project overview). This is the sole Pages deployment owner; documentation PRs and `workflow_dispatch` run the same build in `pull-request.yml` without publishing, and `daily`/`weekly`/`stable` pushes skip the docs rebuild. Historical and research material stays in the repository (links to it rewrite to GitHub `HEAD`). The design map, target renders, and static Widgetbook publish with Hosting on `develop`, `daily`, `weekly`, and `stable`.
  - Push path decisions come from `local_ci.py --release-filters`; the workflow's `on.push.paths` is their union, so pushes that touch none boot nothing. There is no workflow-level concurrency: each operation keeps its former group at job level, so a scheduled promotion and a channel push never cancel each other.
- `agent-ops.yml` (`Agent Ops`) — autonomous agent operations, one concurrency group per operation and item:
  - `implement` (issues labeled `triage/ready-for-agent`, or dispatch): runs the `implement-issue` agent workflow and opens a draft PR. Only a run with status `succeeded` may open its PR ready for review (verified healing fixes with `AUTO_HEAL_MERGE`); any other status, such as `unavailable` from a provider usage limit, keeps the PR a draft titled `(incomplete)` with an `<!-- agent-run: incomplete -->` marker the merge gate refuses (#516).
  - `review` (`pull_request_target` `opened`, `ready_for_review`, `synchronize`, `reopened`, trusted `@foodsavr-agent review` PR comments (OWNER/MEMBER/COLLABORATOR), or dispatch): one repository variable, `AGENT_REVIEW`, picks whether automatic reviews run (#921, replacing `AUTO_REVIEW` from #594). Any value other than `false` (case-insensitive) is on: PR events run automatic reviews (`vars.AGENT_REVIEW != '' && vars.AGENT_REVIEW != 'false'`) and the merge gate requires the attestation while it merges. Unset, empty or `false` is off: no automatic review runs and the gate merges without an attestation ([agent-system.md](agent-system.md#31-trusted-author-auto-merge--adaptive-review-policy)). In both states dispatch (`./foodsavr pr review --pr <n>`) and trusted PR-comment requests still review; switch with `./foodsavr pr agent-review on|off`. A value naming a harness in `.agents/runners/providers.json` (for example `AGENT_REVIEW=claude`) pins the route to that harness with fallback on window exhaustion, bypassing the pin visibly in `agentctl status` and the gate summary; an unknown name fails closed to auto (#945). The review step installs each harness presence-gated via `scripts/agents/install-ci-providers.sh` (credential names in `scripts/secrets/registry.toml`, harness set in `providers.json`), and the harness choice comes from the shared `resolve_route` resolver in `scripts/agents/harness_usage.py`, whose decision is also printed by `python3 scripts/agents/harness_usage.py --report` / `./foodsavr agents harness-usage`. It classifies non-draft, same-repository PRs via `scripts/github/pr_review.py`, computes a canonical `patch_id` (invariant across hunk line-offset shifts and file ordering, sensitive to binary hashes), carries over prior trusted approvals across patch-equivalent rebases (re-verified fail-closed in the privileged `Record review and attest` job without invoking any model), otherwise stages `.agents/state/pr-<N>.json` and `.md`, executes `integrate-pr.json` at the required adaptive review tier (`fast`, `balanced`, `deep`, or `human`, which is advisory because that tier is `owner merge`; `exempt` skips model invocation), records decisions on the `agent-review-history` branch, and posts a head-bound attestation comment (`<!-- agent-review: ... -->`). A separate `Wake the merge gate` job, the only one with `actions: write`, then dispatches the gate.
  - `audit`: the [nightly agent-system audit](agent-system.md#nightly-agent-system-audit) at midnight Europe/Oslo, or dispatch with `force`.
  - `incident` (owner-triggered dispatch): runs `pr_review.py bisect-learn` on the default branch and persists the escalating incident to the `agent-review-history` branch.
- `ops-maintenance.yml` (`Ops & Maintenance`) — `labels` syncs labels on issue/PR lifecycle changes (excluding `synchronize` and `closed`) with per-item concurrency; `fault-intake` (`repository_dispatch` `monitoring_fault`, every six hours, or dispatch) routes faults into deduplicated issues; `web-monitor` probes the live site every six hours or on dispatch; `feedback-intake` (every six hours at :33, or dispatch; strictly opt-in #934) polls the `#835` Firestore feedback collection and routes corroborated, redacted clusters toward issues and bounded PRs — it runs only when repository variable `FEEDBACK_INTAKE_ENABLED=true`, dispatches `agent-ops.yml` only when `AUTO_FEEDBACK_PR_ENABLED=true` (both default off, so forks and unprovisioned environments skip cleanly), and supports `dry_run`; `deployment-poll` polls deployment levels daily (see [Deployment level](#deployment-level)); `warm-caches` (daily 02:17 UTC on `develop`, or dispatch) warms and refreshes `develop`-scoped CI caches (Flutter/`build_runner`, ADR 0002 Dart `test-hashes`, Gradle, Firebase emulators, Playwright Chromium, and Android AVD) so PR jobs inherit warm base caches.
- `manual-tools.yml` (`Manual Tools`) — dispatch-only developer utilities (`tool`): `android-drive-test` (see [Android test APK for manual testing](#android-test-apk-for-manual-testing)).
- `issue-attribution.yml` (`Issue attribution`) — flags issues on `opened`/`edited` that look agent-authored but carry no `Agent-Session` footer (#1194): `scripts/ci/check_issue_attribution.py` labels `attribution/missing` and comments once, exempting valid footers, `none (human)` bodies, bot authors and non-agent-shaped bodies, and removes the label once the body conforms. It is detection, not a gate: GitHub cannot reject an issue, so it always exits 0 after acting.
- `beta-project.yml` (`Beta Project Sync`, #1209) — keeps the "Beta production release" GitHub project (users/JoachimTislov/projects/3, epic #1157) in sync with the `beta` label: on issue/PR `labeled`, `unlabeled`, `closed` and `reopened` events where the `beta` label is present, it adds the item to the project and sets Status to `Todo`, or to `Done` when the item is closed. The default `GITHUB_TOKEN` cannot write to ProjectsV2, so it uses the `BETA_PROJECT_TOKEN` fine-grained PAT (project write scope, registered and set through `scripts/secrets/rotate.py`); without the secret the job skips with a notice instead of failing. One concurrency group per item with cancel-in-progress.
- `codeql.yml` (`CodeQL`, #1219) — on PRs and pushes to `develop` touching `android/**`, `.github/workflows/codeql.yml`, or `.github/codeql/**`, plus an unconditional weekly schedule (Wednesday 04:17 UTC) and dispatch. CodeQL has no Dart extractor, so Dart/Flutter code (`lib/`, `packages/`, `test/`) is not scanned; the workflow covers the only CodeQL-supported code in the repo, the native Kotlin under `android/` (`java-kotlin`, `build-mode: manual`): it builds the development debug APK with the repo's standard setup actions so CodeQL can trace that build, then uploads results to the Security tab (`security-events: write`). Configuration lives in `.github/codeql/codeql-config.yml`.
- Check rollups filter by workflow and job, never by workflow alone (`scripts/github/checks.py`): the merge gate, review, label sync, and promotion jobs are ignored, while failures of other jobs in the shared workflows (implementation, audit, monitoring, deploys) count. Names of the retired workflows stay matched for runs on older heads. The rules are data in `.github/check-classes.json` ([Green CI](#green-ci)).
- `scripts/ci/local_ci.py` — local mirror of CI for changed areas (diffing against `origin/develop` by default; `./foodsavr check ci`); `pull-request.yml` runs its `agents`, `docs`, and `release` groups, `infra` covers `scripts/infra/test_*.py`, and its `dart` group is kept equal to `_reusable-dart-checks.yml`, which also pins the Flutter version. Group `paths` are the workflow scopes; `local_paths` only extend local coverage. The `agents` group discovers Python tests per directory (`unittest discover -p 'test_*.py'` over `scripts` and `scripts/agents`, `cli`, `github`, `secrets`, `setup`, `monitoring`, `ci`, `web`, `human`), so new test files run without a list edit; it also runs `scripts/ci/check_web_js.py` over `web/**` because Dart analysis excludes that tree. Any `scripts/ci/*.py`, `scripts/cli/*.py`, `foodsavr`, `web/**`, `scripts/seed_global_catalog.py`, `scripts/test_*.py`, `lib/mock_data/global_products.dart`, or `lib/constants/product_categories.dart` change (as well as `daily` pushes and full dispatches) runs `Agent system validation`.
- The `.githooks/pre-push` hook (`./foodsavr setup hooks`) runs `check_pr_base.py` and `local_ci.py --pre-push`, which only runs fast checks: a clean `git status`, `check_logs.py`, and for changed files `py_compile`, `actionlint` (workflows), `dart format` (Dart), `check_localizations.dart` (Dart or `assets/translations/`) and `check_shape_sync.dart` (models, schemas, registries, Remote Config templates, deleted Dart files). It runs `flutter pub get` only in a worktree without resolved packages, and skips a check whose tool is missing. build_runner, full analysis, the docs build and the test suites are left to PR CI.
- `scripts/ci/relevant_tests.py [paths…]` lists (`--print`, default) or runs (`--run`, without coverage) the tests affected by the diff against `origin/develop`: Dart tests by import closure and matching name, Python tests by name and referenced files, and Playwright specs by path heuristics. It is a convenience, not a gate.
- For matching pushes or non-fork, non-draft PRs, the `Firestore security rules` job runs the `firestore-rules/` Jest suite against the tracked `firestore.rules` in the Firestore emulator. Changes to `firestore.rules` or `firestore-rules/**` trigger it. Live web deploys also release the tracked rules through the Firebase Rules API when a Google access token is available, otherwise `firebase deploy --only firestore:rules`. A rules failure prints the Firebase response and fails the deploy. The deploy identity needs `roles/firebaserules.admin` from `./foodsavr setup infra gcp --env <environment> --apply`; `./foodsavr deploy rules --env <environment> --apply` remains the manual bypass ([ADR 0010](decisions/0010-track-firestore-rules-during-test-phase.md)).
- Default-branch (`develop`) ruleset requires PRs (rebase only), linear history, and up-to-date branches. The desired check set lives in `.agents/github/default-branch-ruleset.json`. Release branches (`daily`, `weekly`, `stable`) enforce linear history, no force pushes, no deletion, and fast-forward-only promotion.

Every automated step has a manual bypass that runs the same script locally with your own login, or dispatches the workflow: `./foodsavr doctor menu` lists them with what each needs from you (`scripts/human/menu.toml` is the single source; `scripts/human/test_humanctl.py` fails when an entry does not resolve). Examples: `./foodsavr pr merge` (the owner-merge path: merges only when the [Green CI](#green-ci) readiness rule holds, required checks and `Validation result` are green, and the review safeguards pass, bound with `--match-head-commit` to the head it reports; an owner-merge PR needs `--override-review --reason "..."`), `./foodsavr pr validate`, `./foodsavr deploy promote`, `./foodsavr deploy web`.

Workflow secrets fail gracefully. Missing `CODECOV_TOKEN` skips the optional coverage upload
with a warning. Release and Drive credentials remain explicit prerequisites;
their jobs stop with a named missing-secret error before attempting a publish.

## Green CI

"CI is green" means every blocking check has finished green: on a PR head, each `first-party` check (this repository's workflow jobs, except declared `advisory` jobs); on each long-lived branch, the latest run of each workflow (#635). `third-party` checks and `advisory` jobs never block a merge.

- **Classes.** `.github/check-classes.json` declares them; `scripts/github/checks.py` is its only reader. `first-party` (GitHub Actions workflows of this repository) blocks. `third-party` (check runs from other apps) and `advisory` (named first-party jobs whose result does not block a merge: feedback jobs, and the merge gate, review, label sync and promotion jobs, which are no verdict on the head they run for) never block and never count as green. A check that matches no rule is `first-party`, so a new check fails safe.
- **Readiness of a head.** Every blocking check, the latest effective run of each (see duplicate-run avoidance above), has completed as `success`, `skipped` or `neutral`, and at least one exists. None is queued, in progress, failed, canceled, timed out or stale. Non-blocking checks are ignored even while pending. `rollup_state` (merge gate, merge train, promotion) and the readiness command apply the same rule.
- **One command for every merge path.** `python3 scripts/github/checks.py ready <PR>` exits 0 only when the rule holds, prints each blocking check, and names the head SHA to pass to `--match-head-commit`. The merge gate applies the rule to the live head right before each merge, after its ADR 0012 switch re-read, and skips a merge whose head moved or is not ready. The `pr-merge` skill and any agent merge run the command first. A merge made with a blocking check pending or red is a defect. GitHub native auto-merge checks only the ruleset's required checks, so its user runs the command too.
- **GitGuardian follow-up.** A failed GitGuardian check never blocks a merge. The gate step runs `scripts/github/gitguardian_followup.py` for open PR heads (including PRs merged in that run) and the heads of `develop`, `daily`, `weekly` and `stable`: it opens or updates one `risk/security` issue per PR or branch naming the commit, file, line, detector, the registered secret it found on the flagged line, its groups from `scripts/secrets/registry.toml`, and `scripts/secrets/rotate.py --group <NAME>` (AGENTS.md, Secrets). It never copies the value. A flagged line with no registered private secret that is a test fixture or holds only `public = true` names records the reason and closes the issue. One failed PR or branch never stops the others. A closed issue stays closed until its findings change. A failed follow-up fails the gate run after its merges.
- **Branch health.** `agentctl status` reports `delivery/branch-ci`: the latest completed run of each active workflow (queried per workflow in pages of 20, read until one holds a run with a verdict, so a busy workflow cannot hide another) on the default branch and the topology's channels (`develop`, `daily`, `weekly`, `stable`). PR- and issue-scoped events (`pull_request*`, `issues`, `issue_comment`) are left out; a canceled, skipped or stale run is no verdict, so the previous run decides. Each run is judged by its own conclusion; the classes decide merge readiness only, so a red merge-gate run on `develop` counts. A red run gives `Failed` with one `[agent]` remediation that links the run; its ready count is the branches without a red run.

## Firebase Hosting

The `hosting` operation of `release.yml` first resolves an environment and Hosting site from `deploy/instance.yaml`
(`levels env --channel`; see [deployment-levels.md](deployment-levels.md)): a push to a release
channel deploys live to the environment that declares it, `develop`, `daily` and `weekly` to their
own sites in the `test` project (GitHub Environment `test`) and `stable` to `production`.
Each of those channel sites also serves `/design/` (the design map and target renders) and
`/widgetbook/` (a static `flutter build web -t tool/widgetbook/main.dart` of that commit).
The release app bundle stays `lib/main.dart` and does not include Widgetbook. Specs and MkDocs
are not copied onto Hosting. The Widgetbook compile uses the same empty `assets/.env` as the
release app build, because both read the app pubspec.
`workflow_dispatch` (`operation: hosting`) takes inputs `environment` (default `auto`: the environment deploying the branch
for live, `staging`, else `test`, for previews) and `channel` (default: the branch). A live dispatch
whose channel the selected environment does not deploy fails with an error listing the valid
environment and channel pairs; `./foodsavr deploy web` refuses the same. It builds the web
app with the remote-backend app flavor (`--dart-define=FLAVOR=production`; web builds cannot pass
`--flavor`) and `--dart-define=DEPLOY_ENVIRONMENT=<environment>`, which selects that environment's
Firebase options, and deploys to its Firebase project, web app and site. All deployments are skipped unless the owner explicitly sets repository variable
`FIREBASE_HOSTING_ENABLED=true` (bare boolean/enum switches such as `FIREBASE_HOSTING_ENABLED`, `AUTO_MERGE`, `AGENT_REVIEW`, `AUTO_HEAL_ENABLED`, `AUTO_HEAL_MERGE`, `FIREBASE_PLAN`, and `RELEASE_TOPOLOGY` stay on `vars.*` until #1111 migrates them to a non-colliding secret bundle, preventing `"true"`/`"spark"`/`"single"` from masking `$GITHUB_OUTPUT` lines). Keep it unset while Hosting is disabled;
merging the workflow does not authorize enabling it.
Previews are manual only (`workflow_dispatch`, target `preview`: channel named after the branch,
expiring after input `expires` (default `4h`), linked on its PR; target `live` deploys live). It signs in
keylessly (Workload Identity Federation) and generates the selected environment's web-only
Firebase options from the Firebase API at build time
(`scripts/web/write_web_config.py`). A deploy is skipped, never failed, with a step summary naming
the bypass `./foodsavr deploy web --env <env> --channel <channel> --apply` and the fix `./foodsavr setup` when the environment
is not provisioned (`provisioned: false`), when `GCP_WORKLOAD_IDENTITY_PROVIDER` or
`GCP_DEPLOY_SERVICE_ACCOUNT` (suffixed per non-production environment, e.g. `_TEST`) is missing, or
when the service account belongs to another project than the environment's. Build and deploy logic
lives in `scripts/web/deploy_web.py`, shared by the workflow and `./foodsavr deploy web`. On `daily`, `weekly`, and `stable` pushes, `hosting-deploy` waits for `Evaluate release gate`; `develop` pushes and manual dispatches skip the gate. After every hosting run that does not fail (and was not blocked by `release-gate`), `Probe live web app` probes the site a live deploy replaced (`https://<site>.web.app`) with its resolved environment (`test` or `production`), else (preview or skipped deploy) `MONITOR_TARGET_URL` as `production`, using the default branch's monitor scripts. `fault_intake.py` tags healing issues with `<!-- healing-environment:<env> -->` and deduplicates per `(fingerprint, environment)`, and `verify_and_close.py` matches the probed environment so a clean `test` probe never closes an open `production` healing issue.
`scripts/web/write_web_config.py` includes the `firestore.rules` config in `firebase.json` when present and marks every Hosting file `Cache-Control: no-cache, max-age=0, must-revalidate` so browsers revalidate stable Flutter asset names after a deploy. Every supported web build path (`./foodsavr run build web`, the `build-web` job in `release.yml`, and `scripts/web/deploy_web.py build`) stamps `build/web/sw.js` with the bundle digest (`__BUILD_ID__`) and writes `release.json` so each release installs a new service worker and removes old caches; the page registers it with `updateViaCache: 'none'`. Hosted builds embed the release revision (`APP_RELEASE`), a sha256 over the bundle inputs (`lib/`, `packages/`, `assets/`, `web/`, `pubspec.*`, `build.yaml`) computed by `scripts/web/deploy_web.py revision`, so it moves only when the compiled app changes, not on docs/CI-only commits (#1046); open pages compare it with `/release.json` on startup, resume, and periodically and show a global Refresh banner on every screen when a newer build is deployed. A live deploy releases the tracked rules after Hosting; a rules failure prints the Firebase response and fails the deploy, naming `./foodsavr setup infra gcp` and `./foodsavr deploy rules`. `ANDROID_APK_URL` (`/android` redirect), `INTEGRATION_BFF_URL` (injected via `--dart-define=INTEGRATION_BFF_URL=...`), and web-only `WEB_ENV_B64` are optional.
`RECAPTCHA_ENTERPRISE_SITE_KEY` is optional only while App Check enforcement for
Firestore and Storage is `UNENFORCED`.
Before each deploy `scripts/web/hosting_storage_guard.py` flags builds over 5 GB and keeps Hosting storage
in budget: above 8 GB it deletes preview channels oldest-first and skips a
preview that would not fit; a live deploy may also delete live versions older
than the 3 latest to stay under 10 GB, and fails only if that is not enough.
Hosted web builds keep the served `assets/.env` empty, including the Widgetbook compile, and intentionally do not bundle the mobile-only `APP_ENV` secret because third-party store integrations are `mobile_only` on web. When optional public web-only config is supplied via `WEB_ENV_B64` (or local `WEB_ENV_FILE`) or `INTEGRATION_BFF_URL`, `scripts/web/deploy_web.py` refuses credential-like keys in dotenv payloads, masks `BUNDLED_ENV_B64`, `INTEGRATION_BFF_URL`, and `WEB_ACCESS_CODE` in Flutter build logs, and passes them via `--dart-define=...`, while local `flutter run` still reads local `assets/.env` (and `deploy_web.py local` falls back to local `assets/.env` for `INTEGRATION_BFF_URL` rather than querying a GitHub variable). Workflows prefer GitHub Actions `secrets.*` for identifiers, URLs, keys, and JSON payloads (falling back to legacy `vars.*` during migration tracked in #1111), while keeping bare boolean/enum switches on `vars.*` until #1111 moves them to a non-colliding secret bundle. An absent or empty web env is valid: the app starts with an empty environment (`lib/utils/env_loader.dart`) and integrations that need keys fail at use time.

## Cloud infrastructure

`infra/terraform` manages the GitHub deploy identity (one branch-and-environment
binding per release channel the environment deploys), the channels' extra Hosting
sites, web API key referrer restriction and App Check (reCAPTCHA Enterprise;
enforcement `UNENFORCED` until every client is registered) for one environment,
plus a monthly budget when the environment is on `firebase-blaze`. Apply with `ENV=<flavor> scripts/infra/apply.sh`
(owner gcloud login; values from `deploy/instance.yaml`). Existing GCS state
is retained; fresh Spark instances use private local state under
`.deployment-state/<project>/<flavor>`, which the owner must back up.
It also sets the Actions variables when `gh` is logged in.
Newcomers start with `scripts/infra/bootstrap.sh`
(prerequisites, human-only steps, then `apply.sh`).

## Deployment level

Deployment levels (ADR 0005) are checked in two places. On pull requests touching manifests,
deployment tooling, infrastructure, or the release and deployment workflows, `pull-request.yml` formats,
analyzes, and tests the package, validates manifests, and tests bootstrap
state selection and API-key discovery offline (`.github/actions/deploy-levels-check`). Daily (cron) and on
`workflow_dispatch`, the `deployment-poll` operation of `ops-maintenance.yml` runs the same check, then polls every cloud environment (matrix;
state per environment in `actions/cache`) and keeps one open issue labeled
`deployment-level` updated while any recommends `warn` or `promote`. Recommend-only:
there is no apply job; missing Workload Identity variables skip polling with a warning; `./foodsavr deploy poll --env <env>` polls with your own login.

## Versioning and release tags

The app version is the `version: MAJOR.MINOR.PATCH+BUILD` line of `pubspec.yaml` and follows [semantic versioning](https://semver.org). Flutter uses `MAJOR.MINOR.PATCH` as the Android `versionName` and iOS marketing version, and `BUILD` as the Android `versionCode` (`android/app/build.gradle.kts`) and iOS build number.

Choose the bump by the most significant change in the release:

- **MAJOR**: a breaking change for users, or a data or schema migration that is not backward compatible.
- **MINOR**: a new user-facing feature that is backward compatible.
- **PATCH**: fixes, copy, and styling.

A bump of any part resets the lower parts (major resets minor and patch; minor resets patch) and always increments `BUILD` by one, because store builds must increase monotonically.

The bump happens at merge time, once per merged change, on `develop`: a post-merge step (`scripts/github/post_merge.py`, run by `merge-gate.yml` on pushes to `develop`) compiles pending changelog fragments and applies one patch bump on a rolling single-commit maintenance branch (`chore/post-merge-changelog-version`) targeting `develop`, opening or updating one ready PR for the merge gate to rebase-merge cleanly (preserving `develop`'s zero-bypass PR and green-CI ruleset). Feature PRs never edit the `version:` line — `scripts/ci/check_no_version_bump.py` fails such a PR (allowing only `chore/post-merge-changelog-version` when it touches strictly `assets/changelog/**` and a version-only `pubspec.yaml` hunk), and `version:`-only `pubspec.yaml` hunks plus `assets/changelog/**` are excluded from PR Dart/Web/reuse scopes (`scripts/ci/select_tests.dart`, `scripts/ci/local_ci.py`, `scripts/ci/already_tested.sh`) while `scripts/ci/compile_changelog.py --check` validates changelog and fragment structure in preflight (#1166, #1167). Do not bump again for each promotion along `daily`, `weekly`, and `stable`, which only fast-forward the same commits. To preview a bump without applying it, run `./foodsavr run version-bump <major|minor|patch>` (omit `--apply` or pass `--dry-run`); it rewrites only the `version:` line (`scripts/version/bump_version.dart`) and prints the old and new values. The release pipeline consumes the merge-time version from `pubspec.yaml` on the channel branches as before.

User-visible changes do not edit `assets/changelog/en.md` / `nb.md` either: a PR adds fragments under `assets/changelog/fragments/` (`<PR number>.en.md` / `.nb.md`), and the same post-merge step compiles the day's entries into both shared files (#1166).

No workflow creates release tags today. When you tag a release by hand, tag the commit that carries the bump as `vMAJOR.MINOR.PATCH`, matching `pubspec.yaml` without the build number. The Android Play upload derives its version code from `ANDROID_VERSION_CODE_BASE` plus the Release run number (see [Android test APK for manual testing](#android-test-apk-for-manual-testing)), not from `BUILD`.

## Android test APK for manual testing

For a direct test install, dispatch the `android-drive-test` tool of
`manual-tools.yml` (`./foodsavr deploy android-apk`). It builds the production flavor against the existing
Firebase test project and uploads the APK directly to Drive. It does not upload
an Actions artifact, publish to Play, or write an APK into the repository. The
automatic Android delivery workflow and Play internal deployment have been
removed.
The workflow requires `GOOGLE_DRIVE_FOLDER_ID`,
`GOOGLE_DRIVE_OAUTH_JSON`, and `ANDROID_APP_CHECK_DEBUG_TOKEN` (an App Check
debug token registered for the test project's Android app). It reads the test
project's Firebase defines from the `FIREBASE_DEFINES_TEST` secret (or legacy variable) and
derives the matching native Android configuration from them
(`scripts/ci/write_android_test_config.sh`), and passes `INTEGRATION_BFF_URL`
via `--dart-define=INTEGRATION_BFF_URL=...` when configured.
`APP_ENV` (a repository secret holding plain dotenv) or legacy `ANDROID_ENV_B64` may provide the bundled runtime configuration; when absent,
the workflow writes a minimal `assets/.env` (`ENVIRONMENT=production`) without third-party store endpoints. It uses the debug signing
key intended for direct test installation.

For one-time interactive setup, run `bash scripts/release/setup_drive_deployment.sh`.
It lists the available Drive folders and lets you select one, authorizes the
active gcloud account with Drive access, validates the grant, and provisions `GOOGLE_DRIVE_ACCOUNT`,
`GOOGLE_DRIVE_FOLDER_ID`, and `GOOGLE_DRIVE_OAUTH_JSON` through `gh secret set`.
For noninteractive use, pass the folder ID as the first argument or set
`GOOGLE_DRIVE_FOLDER_ID`.
If gcloud requires a custom OAuth client, set `GOOGLE_OAUTH_CLIENT_ID_FILE`.
The helper never writes credentials to the repository or prints the account.

The existing remote Firebase project is the test environment; the production
project is declared in `deploy/instance.yaml` and created by `./foodsavr setup`. Supply that existing project's files for
`com.foodsavr.app`. The Android flavor is named `production` because it uses
a remote backend, but that name doesn't make this a production deployment.
The development flavor still uses local Firebase emulators. No new Firebase
project or flavor is required for this testing pipeline.

### GitHub configuration

Set these repository secrets before enabling delivery. Base64 inputs must be
single-line encoded files, for example `base64 -w 0 <file>` on Linux.

| Secret | Value |
|---|---|
| `ANDROID_KEYSTORE_B64` | Existing upload keystore, base64 encoded. |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password. |
| `ANDROID_KEY_ALIAS` | Upload key alias. |
| `ANDROID_KEY_PASSWORD` | Upload key password. |
| `ANDROID_FIREBASE_OPTIONS_B64` | Matching test project's generated `firebase_options.dart`, base64 encoded. |
| `ANDROID_GOOGLE_SERVICES_B64` | Matching test project's `google-services.json` with `com.foodsavr.app`, base64 encoded. |
| `APP_ENV` | Optional mobile runtime `assets/.env` configuration (plain dotenv); never bundled into hosted web builds. |
| `ANDROID_ENV_B64` | Legacy fallback for secret `APP_ENV`: runtime `assets/.env` configuration, base64 encoded. Its contents are bundled into the mobile app; don't include server credentials. |
| `ANDROID_APP_CHECK_DEBUG_TOKEN` | UUID App Check debug token for Android app `com.foodsavr.app` in `foodsavr-test`; run `scripts/human/firebase/create-android-app-check-token.sh`. |
| `GOOGLE_DRIVE_FOLDER_ID` | Destination folder ID, not its full URL. |
| `GOOGLE_DRIVE_ACCOUNT` | The gcloud account authorized for Drive; used only during setup validation. |
| `GOOGLE_DRIVE_OAUTH_JSON` | OAuth JSON containing `client_id`, `client_secret`, and `refresh_token` for a user who can write to the folder. |
| `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` | Play publishing service-account JSON with access to this app's testing releases. |

Normal CI builds compile `lib/firebase_options.dart` without defines (unconfigured; tests and emulators only).
Drive authorization must allow file creation in the selected folder. Use a
durable OAuth grant with the Drive API enabled; the workflow refreshes access
tokens automatically. It preserves the folder's access settings and doesn't
make APKs public. Sign into that account on the phone to download them.

Create/configure the Play Console app for `com.foodsavr.app`, enable the Android
Publisher API, configure Play App Signing, and register internal testers. If
this is a new app, complete its initial Console setup and first release before
expecting API publishing to succeed. The upload key must match the app's
registered upload key. This workflow doesn't create the Play listing.

Android version codes use `ANDROID_VERSION_CODE_BASE` (a repository variable,
default `100000`) plus the parent Release workflow run number. Set the base
above previously published version codes when adopting this workflow; don't
lower it later. If only one upload fails, rerun failed jobs so it reuses the
existing artifact. Rerunning a completed Play upload with the same version code
isn't supported.

### Manual test readiness

Before installing the downloaded APK, configure the chosen Firebase test
project's Authentication providers, Firestore rules/indexes, and test users.
External grocery integrations also need working runtime configuration.
The workflow supplies files; it doesn't deploy those backend resources.

Release and Play-distributed builds use Play Integrity for Firebase App Check.
Register the Play app-signing certificate and verify App Check for internal
installs; a sideloaded release APK signed with the upload key may not meet the
configured Play Integrity policy, so verify that route in the existing Firebase
test project before relying on it for manual testing. Play and sideloaded APKs
may have different signing certificates; switching install sources can require
uninstalling the existing app, which removes its local data.

The downloadable test APK is a production-flavor debug build signed with a
development key, so it uses a fixed App Check debug token instead of Play
Integrity. Create a debug token for Android app `com.foodsavr.app` in the
`foodsavr-test` project with
`scripts/human/firebase/create-android-app-check-token.sh` (which stores
`ANDROID_APP_CHECK_DEBUG_TOKEN` through `scripts/secrets/rotate.py`); the
manual-tools workflow passes it to the build. The app ignores the token outside
non-production debug builds, and a missing token fails the test APK build
instead of producing an APK whose guest and email sign-in cannot pass App
Check. The token is extractable from distributed test APKs, so treat it as
public client config for the test project and delete the previous token in the
Firebase Console when rotating it so old APKs lose access.

After delivery, open the Drive job's summary for **Download Android APK**.
For Play delivery, testers must join through the internal-testing opt-in link
configured in Play Console. Test login, inventory changes, and receipt scanning
against the chosen test backend; a green build doesn't verify those credentials
or external integrations.

### Emulator evidence

The `Android smoke test` job of `pull-request.yml` (manual dispatch, and PRs whenever the Dart job runs) starts isolated Firebase emulators,
builds the development APK with `EMULATOR_HOST=10.0.2.2`, and records startup on
an Android virtual device. Its `android-visuals` artifact contains a screenshot,
startup video, and logs, retained for 14 days, including failure evidence when
available. These visuals show the development backend, not the remote test
project. Integration tests run in the same job after the smoke test.

For local manual testing, start Firebase emulators and use an Android virtual
device with:

```sh
./foodsavr run emulators start
flutter run --flavor development --dart-define=EMULATOR_HOST=10.0.2.2
```

This requires a working Android SDK, accepted SDK licenses, a running virtual
device, Firebase CLI, resolved Flutter dependencies, and regenerated DI code.
When using the agent's device panel, launch and interact through its device
tools after building/installing the app.

## Pausing, Preemption, and Multiplexing Protocol

FoodSavr maintains a strictly linear, rebase-only `develop` history (`required_linear_history`, `allow_rebase_merge: true`, no merge or squash commits, zero admin bypass) feeding fast-forward release promotions (`develop` -> `daily` -> `weekly` -> `stable`). The merge gate has no freeze or priority mode (#625). To land urgent changes ahead of an active parallel batch, or to recover cleanly when sibling agent threads are paused (for example on provider rate limits), use the following protocol:

1. **Pause**: switch merge-gate integration off (`AUTO_MERGE=false`, `./foodsavr pr auto-merge off`). The command cancels and drains active merge-gate runs before confirming the pause. Later runs merge, rebase and speculate nothing, report each ready PR as `paused`, and delete existing `merge-train/pr-*` refs. Paused PRs stay ready, so no batch state is lost.
2. **Preempt**: the owner merges the urgent PR directly (`./foodsavr pr merge --pr <n>`). The gate's queue is oldest-first; there is no priority lane.
3. **Batch and sibling-thread preservation**:
   - Before editing shared files, inspect every open PR's diff and hot-file hunk ranges so preempting PRs stay disjoint from active or quota-paused sibling PRs.
   - Record the pause and preemption as a comment on the active `queue:batch` issue, or on the coordinating issue or affected PR when no batch is active.
4. **Resume**: once the preempting work lands on `develop`, restore integration (`./foodsavr pr auto-merge on`). Paused PRs resume integration on the next gate reconciliation.
5. **Speculative rebase train (multiplexed validation)**:
   - After reconciling merges and updates, `scripts/github/merge_gate.py` builds ephemeral speculative branches `merge-train/pr-<N>` (repository variable `MERGE_TRAIN_DEPTH`: an integer pins the depth, capped at `5`, `0` disables; unset or `explore` rotates through the arms declared in [.agents/tuning.json](../.agents/tuning.json), one per UTC day, so the nightly audit can compare depths) by linearly replaying eligible queued PRs (`develop -> P1' -> P2' -> ... -> Pk'`).
   - Slot 0 (`P1`) validates directly on its own PR branch; slots `1..depth` (`P2..Pk`) are pushed only when their combined `HEAD^{tree}` changes, avoiding duplicate CI runs. Any PR that conflicts on the speculative tip, contains merge commits, or has a failing check rollup on its current speculative tree is ejected from the speculative tip so downstream slots continue validating on the remaining prefix.
   - `pull-request.yml` runs `Check & Test` and Validation on `push` to `merge-train/**` (diffed against `develop`, never triggering deploy/release workflows). When `P1` lands and `P2` rebases onto `develop`, `scripts/ci/already_tested.sh` matches `P2`'s `HEAD^{tree}` byte-for-byte against its green non-skipped `merge-train/pr-<N>` push run (requiring a substantive non-control job and failing closed on fork PRs, tree mismatch, or skipped-only runs) and reuses the result.
   - Speculative refs cover only PRs the gate could merge (never drafts or `owner merge` PRs); `AUTO_MERGE` off or `MERGE_TRAIN_DEPTH=0` cleans up all `merge-train/pr-*` refs. Slot 0 keeps its existing train ref alive until the PR leaves the queue, after which stale refs are deleted automatically.
6. **Linear batch integration (`integration/batch-*`)**:
   - Because user-owned repositories cannot use GitHub's native Merge Queue and rebase-only merges rewrite committer timestamps/SHAs, `scripts/github/merge_gate.py` (with `scripts/github/merge_batch.py`) linearly stacks up to `MERGE_BATCH_SIZE` (default `4`, capped at `8`; `0` or `1` disables) already-validated `BEHIND` ready PRs onto a temporary `integration/batch-<base7>-<hash8>` branch off `origin/develop` and opens one integration PR targeting `develop` so `Pull Request` CI runs once across the combined stack.
   - Already up-to-date (`CLEAN`/`HAS_HOOKS`/`UNSTABLE`) ready PRs still merge immediately with zero CI wait, and a lone `BEHIND` ready PR rebases singly without opening a batch PR.
   - Every constituent PR must individually pass its own PR metadata (`agentctl check-pr`), review policy (`AGENT_REVIEW`), `owner_merge` / `RISK_BYPASS` policy, and initial checks before joining a batch; any candidate that conflicts with the accumulated stack is skipped so remaining PRs still stack and the skipped PR retries on the next round.
   - The integration PR copies deduplicated `Closes: #N` trailers from constituent PR bodies so GitHub closes linked issues natively on rebase-merge, embeds a signed-by-trust manifest (`<!-- merge-batch: ... -->`) verified live against every constituent PR before merge, and is excluded from redundant `Agent Ops: review` runs.
   - When the batch PR passes CI, `merge-gate` rebase-merges it into `develop` (preserving strictly linear history and original commit authorship/`Agent-Session` trailers), audits any per-PR `RISK_BYPASS` holds, closes each constituent PR with a comment linking the merged batch PR and exact landed commit SHAs on `develop`, and deletes the temporary branch.
   - If a batch PR fails CI, `merge-gate.yml` wakes immediately on `integration/batch-*` failure, records the failed member combination, closes the batch PR, and bisects (`max(2, K // 2)`); if a size-2 batch fails, it falls back to single-PR rebase integration so one broken PR or interaction never wedges the queue.

