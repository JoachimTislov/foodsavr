# Postmortem: 2026-12-27 PR integration stalls and improvement analysis

**Date:** 2026-12-27  
**Baseline:** `develop` @ `2b599650` (`1.15.13+60`)  
**Scope:** Epic `#1033` redesign wave integration of merged PRs `#1130`, `#1138`, `#1142`, `#1145`, `#1149`, `#1146`, `#1152`, `#1143`, `#1144`, and `#1147`, queued PRs `#1140`, `#1151`, `#1150`, `#1148`, and `#1153`, plus Dependabot `#1117`  
**Tracking issue:** `#1154`

---

## 1. Executive summary

During the December 27, 2026 integration wave for Epic `#1033`, merging ten redesign pull requests and maintaining five queued pull requests exposed repeated integration stalls and multi-hour throughput loss. Postmortem analysis separates the root causes into two independent failure domains that compounded one another:

- **T3 Code harness and orchestration layer:** `watch_pull_request` silently dropped watches on `MERGED` transitions without waking the orchestrator thread (four consecutive times, including a 62-minute idle stall on `#1147`), delivered duplicate comment wakeups, left branch locks behind on cancelled thread worktrees, and lacked root-checkout edit guardrails and reliable worktree telemetry.
- **FoodSavr repository CI, Merge Gate, and workflow infrastructure:** Per-PR `pubspec.yaml` version bumps and top-of-section `assets/changelog/{en,nb}.md` edits forced 3-way merge conflicts on every `develop` advance, starving the speculative merge train (`0` scheduled slots) and forcing full ~2,489-test CI runs on every rebase. Draft-to-ready toggles serialized two full `Pull Request` runs per PR, Dependabot `#1117` triggered 10+ doomed CI runs on every `develop` push, and local tooling drift caused avoidable re-runs.

Separating fixes across these two boundaries prevents conflating harness reliability bugs with repository pipeline bottlenecks.

---

## 2. T3 Code harness and orchestration findings

These findings are defects or missing capabilities in the T3 Code orchestration harness itself, independent of FoodSavr repository code or GitHub Actions workflows.

### 2.1 Confirmed bug: `watch_pull_request` drops silently on `MERGED` without waking the watching thread

The PR watcher failed to deliver a terminal wakeup on merge four consecutive times across PRs `#1152`, `#1143`, `#1144`, and `#1147`:

- PR `#1147` merged at `2026-12-27T18:58:06Z`, yet the orchestrator thread sat idle for 62 minutes until manually nudged at `20:00Z`.
- On every affected PR, a subsequent `unwatch_pull_request` call returned `wasWatching: false`, confirming that T3 Code cleared the watch upon observing the merge transition without delivering a terminal event to the thread.
- The watcher successfully woke the thread on intermediate events such as CI check failures (`#1144`) and advisory bot comments (`#1152`), but never on `MERGED`.
- Because `<pull_request_linking>` forbids timers and polling (`schedule`, `sleep`, `gh --watch`), any dropped `MERGED` notification permanently stalls a serial integration orchestrator until external human intervention.

### 2.2 Confirmed bug: duplicate wakeups on identical PR comments

On PR `#1152`, T3 Code delivered the exact same `repowise-bot` comment notification twice (`#issuecomment-8124359670`). The duplicate delivery consumed extra orchestrator turns without adding new state, while the same watch still missed the subsequent `MERGED` transition.

### 2.3 Worktree branch locks left behind by cancelled or failed threads

When a delegated thread was cancelled or failed, its worktree remained checked out on its branch. A cancelled thread worktree held `t3/list-row-query-support`, which prevented the replacement thread for PR `#1140` from checking out that branch locally. The replacement thread had to operate on a different local branch (`t3/finish-pr-1122-row-criteria`) and push via an explicit refspec (`HEAD:t3/list-row-query-support`).

### 2.4 No guardrail against root-checkout edits

An earlier session running in the default repository checkout left 17 modified and untracked files on `develop` while parallel worktrees advanced. Without a harness-level warning or guardrail discouraging source edits on the root checkout when worktree orchestration is active, dirty root state silently accumulates and interferes with local verification or later sessions.

### 2.5 No event filtering on `watch_pull_request`

`watch_pull_request` wakes the watching thread for every comment or event with uniform priority. Advisory bot comments wake the orchestrator identically to required-check failures, review rejections, or terminal state transitions, creating turn churn during active integration queues.

### 2.6 Thread and worktree visibility gaps

Operational introspection tools returned incomplete state during parallel delegation:

- `t3_thread_list` returned `worktreePath: null` for many delegated threads that actively owned worktrees.
- `t3_thread_launch` stayed in `status: "preparing"` with `branch: null` and `worktreePath: null` without emitting a lightweight ready signal once worktree initialization completed.

---

## 3. FoodSavr repository and CI infrastructure findings

These findings originate in FoodSavr repository workflows, scripts, test suites, and branching practices, independent of the T3 Code harness.

### 3.1 Draft -> push -> ready toggle serialized two full `Pull Request` runs per PR

In `.github/workflows/pull-request.yml` (line 60), `concurrency.cancel-in-progress` evaluates to `false` when `github.event.action == 'ready_for_review'`:

```yaml
cancel-in-progress: ${{ (github.event_name == 'pull_request' && github.actor != 'dependabot[bot]' && github.event.action != 'edited' && github.event.action != 'ready_for_review') || startsWith(github.ref, 'refs/heads/merge-train/') }}
```

When an agent toggled a PR through `gh pr ready <N> --undo` -> `git push` -> `gh pr ready <N>`, the draft `synchronize` event started `Check & Test` for roughly 10 minutes while holding `Validation result`, queueing the subsequent `ready_for_review` run behind it instead of running or upgrading validation cleanly:

| PR | Draft `synchronize` run | Ready `ready_for_review` run | Observed impact |
| --- | --- | --- | --- |
| `#1147` | `52154365518` (`18:43:46Z`–`18:53:47Z`) | `52154366148` (`18:54:11Z`–`18:57:46Z`) | ~10 min draft run blocked `ready_for_review` validation |
| `#1143` | `52147639589` | `52147642343` | Same two-run serialization pattern |
| `#1146` | `52141188208` | `52141188679` | Same two-run serialization pattern |

### 3.2 Per-PR `pubspec.yaml` version bumps and shared changelog edits starve the Merge Train and defeat incremental CI

Three repository conventions interact to prevent speculative merge-train batching and incremental CI reuse whenever multiple feature PRs are open in parallel:

- **Merge train starvation:** Merge Gate run `52156074220` (`Merge-train depth 1`, with `RISK_BYPASS` active at `all`) reported all five open feature PRs (`#1140`, `#1148`, `#1150`, `#1151`, `#1153`) as `blocked / conflicts with develop`. Consequently, `plan_train` in `scripts/github/merge_gate.py` scheduled `0` speculative merge-train slots.
- **Full-suite fanout and broken reuse from `pubspec.yaml`:** `pubspec.yaml` appears in `selfScope` in `scripts/ci/select_tests.dart` (line 53), in scope filters in `scripts/ci/local_ci.py`, and in the `scripts/ci/already_tested.sh` pathspecs called from `.github/workflows/pull-request.yml`. Because every user-visible PR bumps the single `version:` line in `pubspec.yaml`, every rebase invalidates CI reuse and forces the full ~2,489-test Relational Dart suite plus Web and Android validation (~10–14 minutes per PR).
- **Guaranteed changelog merge conflicts:** Every user-visible PR appends entries at the top of `## 2026-12-27` in `assets/changelog/en.md` and `assets/changelog/nb.md`, guaranteeing 3-way merge conflicts across concurrent PRs on every merge to `develop`.

### 3.3 Local environment and test-selection traps

Three local verification gaps added avoidable CI retries and manual cleanup during rebases:

- **Targeted local tests missed cross-view regressions:** PR `#1144` passed `app_breadcrumbs_test.dart` locally but failed `test/views/catalog_review_queue_view_test.dart:165` in CI run `52150644294`, costing an additional 12-minute CI cycle because relational test selection was not run before push.
- **Local SDK drift dirtied `pubspec.lock`:** Running local `flutter test` or `flutter pub get` modified `pubspec.lock` entries (`test`, `test_api`, `test_core`), requiring repeated `git checkout -- pubspec.lock` resets to keep commits clean.
- **Python bytecode files crashed Dart repo-scan tests:** Running Python helper scripts without `PYTHONDONTWRITEBYTECODE=1` left `scripts/**/__pycache__/*.pyc` files in the tree. `test/features/third_party_integration/rema_client_removed_test.dart` walks `scripts/` recursively and calls `entity.readAsStringSync()` without skipping binary `.pyc` files or `__pycache__` directories, failing on UTF-8 decode.

### 3.4 Dependabot PR `#1117` CI failure storm on every `develop` push

Dependabot PR `#1117` (`build_runner 2.16.2+1`) fails `flutter pub get` with `Consider downgrading your constraint on build_runner: flutter pub add dev:build_runner:^2.16.1`. Despite this deterministic resolution failure, Dependabot and gate activity triggered 10+ failing CI runs (`52144521108` through `52156192898`) across the day as `develop` advanced, consuming runner capacity and creating alert noise.

### 3.5 Unstacked parallel branches with semantic overlap

PRs `#1148` and `#1153` were implemented directly against pre-`#1150`/`#1151` `develop` instead of being stacked on their prerequisites or deferred. When `#1150` and `#1151` progressed, `#1148` and `#1153` accumulated structural overlap around `ModeFab`, `ShowModeButtonSettings`, and the single-page `SettingsView`, turning routine rebases into manual semantic reconciliations.

---

## 4. Prioritized recommendations

Recommendations are separated by ownership boundary and prioritized as `P0` (unblocks stalls and queue throughput immediately), `P1` (eliminates recurring wasted CI/orchestrator cycles), and `P2` (hardens ergonomics and developer/agent velocity).

### 4.1 T3 Code harness and orchestration

These changes target the T3 Code runtime, PR watcher subsystem, and worktree lifecycle manager.

| Priority | Recommendation | Target component | Expected impact |
| --- | --- | --- | --- |
| `P0` | Emit a guaranteed terminal wakeup on `MERGED` and `CLOSED` transitions before clearing the watch record in `watch_pull_request`, and persist delivery acknowledgment so terminal events cannot be dropped silently. | T3 Code PR watcher (`watch_pull_request`) | Eliminates indefinite orchestrator stalls after PR merges (prevented 4 stalls including a 62-minute idle period on `#1147`). |
| `P1` | Deduplicate PR watch comment wakeups by `(commentId, updatedAt)` and add optional trigger filters (for example, suppressing non-blocking bot comments while always delivering check failures, review decisions, and terminal states). | T3 Code PR watcher (`watch_pull_request`) | Stops duplicate-turn churn (such as `#1152` `#issuecomment-8124359670`) and reduces noise from advisory bot comments. |
| `P1` | Auto-prune worktrees or detach `HEAD` when a delegated thread is cancelled or fails; add an optional guardrail warning or blocking direct source edits on the root project checkout when worktrees are active. | T3 Code worktree manager and checkout guardrails | Prevents stale branch locks (such as `t3/list-row-query-support` on `#1140`) and avoids dirtying the root `develop` checkout. |
| `P2` | Populate `worktreePath` reliably in `t3_thread_list` for active delegated worktrees and emit a lightweight ready signal once `t3_thread_launch` finishes worktree provisioning. | T3 Code thread registry (`t3_thread_list`, `t3_thread_launch`) | Improves multi-agent observability and removes ambiguity around threads stuck in `status: "preparing"`. |

### 4.2 FoodSavr repository and CI infrastructure

These changes target FoodSavr scripts, GitHub Actions workflows, test guards, and queue discipline.

| Priority | Recommendation | Target files / components | Expected impact |
| --- | --- | --- | --- |
| `P0` | Teach `scripts/ci/select_tests.dart`, `scripts/ci/local_ci.py`, and `scripts/ci/already_tested.sh` to ignore `version:`-only hunks in `pubspec.yaml` (mirroring `scripts/ci/dep_impact.py`), and move `pubspec.yaml` version bumps out of individual feature PRs to merge time or release cut. | `scripts/ci/select_tests.dart`, `scripts/ci/local_ci.py`, `scripts/ci/already_tested.sh`, release/versioning workflow | Restores incremental relational test selection and CI reuse across rebases, cutting routine rebase verification from 10–14 min full suites back to affected subsets. |
| `P0` | Replace direct edits to shared `assets/changelog/en.md` and `assets/changelog/nb.md` with per-PR changelog fragment files compiled post-merge (or at release cut). | `assets/changelog/en.md`, `assets/changelog/nb.md`, changelog assembly script, `scripts/github/merge_gate.py` | Keeps parallel feature PRs in `CLEAN` or `BEHIND` state instead of `CONFLICTING`, unlocking `plan_train` speculative merge-train batching in `scripts/github/merge_gate.py`. |
| `P1` | Skip draft/ready toggling on single-push rebases, and update `.github/workflows/pull-request.yml` so a `ready_for_review` event on the same `head.sha` starts `Validation` without blocking behind an in-progress draft `Check & Test` run. | `.github/workflows/pull-request.yml`, agent rebase/PR conventions | Eliminates serialized double workflow runs (~10 min saved per affected PR as seen on `#1143`, `#1146`, and `#1147`). |
| `P1` | Quarantine or close Dependabot PRs that fail `flutter pub get` (including `#1117`) and disable automatic Dependabot rebases in favor of `scripts/github/merge_gate.py`, which skips red heads. | `.github/dependabot.yml`, `scripts/github/merge_gate.py`, PR `#1117` | Stops 10+ wasted CI runs per day whenever `develop` advances past a broken dependency constraint. |
| `P2` | Run `dart run scripts/ci/select_tests.dart origin/develop` locally before pushing; update `test/features/third_party_integration/rema_client_removed_test.dart` to skip `__pycache__` and `*.pyc` files and export `PYTHONDONTWRITEBYTECODE=1` in `Makefile` and hooks; align the local Flutter SDK or default local test commands to `--no-pub`; stack semantically dependent feature branches (`#1148`, `#1153` on `#1150`/`#1151`). | `test/features/third_party_integration/rema_client_removed_test.dart`, `Makefile`, `.githooks/` or local hook scripts, queue planning workflow | Catches cross-view regressions locally (such as `#1144`), eliminates `.pyc` test crashes and `pubspec.lock` churn, and prevents manual semantic rebase conflicts. |
