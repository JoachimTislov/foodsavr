# Postmortem: 2026-12-27 PR integration stalls and improvement analysis

**Date:** 2026-12-27  
**Baseline:** `develop` @ `b90a53b9` (`1.15.14+61`; now includes `#1155` and `#1140`, with `#1117` closed and `#1151`, `#1150`, `#1148`, and `#1153` remaining)  
**Scope:** Epic `#1033` redesign wave integration of merged PRs `#1130`, `#1138`, `#1142`, `#1145`, `#1149`, `#1146`, `#1152`, `#1143`, `#1144`, `#1147`, `#1155`, and `#1140`, queued PRs `#1151`, `#1150`, `#1148`, and `#1153`, closed Dependabot PR `#1117`, and the stalled integration thread `Integrate all open PRs into develop` (`mcp:launch:38590cbcffd891104ce07c8f03a79662d514c6862ae7fb8f2653fe988ddf4039`)  
**Tracking issue:** `#1154`

---

## 1. Executive summary

During the December 27, 2026 integration wave for Epic `#1033`, merging twelve pull requests (`#1130` through `#1147`, report PR `#1155`, and `#1140`) while maintaining four remaining queued pull requests (`#1151`, `#1150`, `#1148`, `#1153`) exposed repeated integration stalls and multi-hour throughput loss. Subsequent observation of the freshly launched integration thread (`mcp:launch:38590...`) confirmed the exact poll-window mechanism behind the stalls and provided a natural experiment validating the repository-side fix.

Postmortem analysis separates the root causes into two independent failure domains that compounded one another:

- **T3 Code harness and orchestration layer:** `watch_pull_request` silently dropped watches on `MERGED` transitions without waking the orchestrator thread six consecutive times across `#1152`, `#1143`, `#1144`, `#1147` (62-minute idle stall), `#1155`, and `#1140` (stalling `mcp:launch:38590...` right after Run #1). Compounding this defect, the launch prompt repeated a strict watch-only rule without an event-driven merge listener. Additional harness issues included duplicate comment wakeups, branch locks left behind on canceled thread worktrees, missing root-checkout edit guardrails, and incomplete worktree telemetry.
- **FoodSavr repository CI, Merge Gate, and workflow infrastructure:** Per-PR `pubspec.yaml` version bumps and top-of-section `assets/changelog/{en,nb}.md` edits forced 3-way merge conflicts on every `develop` advance, starving the speculative merge train (`0` scheduled slots) and forcing full ~2,489-test CI runs on every rebase. Conversely, when conflict-free report PR `#1155` merged while `#1140` was in CI, Merge Gate rebased `#1140` automatically and reused green checks in 47 seconds, directly proving the fix. Draft-to-ready toggles serialized two full `Pull Request` runs per PR, Dependabot `#1117` triggered 10+ doomed CI runs before being closed, and local tooling drift caused avoidable re-runs.

Separating fixes across these two boundaries prevents conflating harness reliability bugs with repository pipeline bottlenecks.

### 1.1 Why the integration flow was poor (end-to-end root-cause chain)

Four systemic layers chained together to turn a routine multi-PR integration wave into an hours-long, stall-prone process:

1. **T3 Code `watch_pull_request` silent drop on fast merges and no-timer deadlock:** Merge Gate auto-merges green PRs 19–23 seconds after the last required check completes. When T3 Code's PR watcher poll misses that narrow window and observes `state: MERGED`, it silently deletes the watch without waking the thread. Because `<pull_request_linking>` forbids timers, sleeps, and polling loops, every dropped merge transition permanently deadlocks a serial orchestrator until manual intervention.
2. **Parent prompt repeating the broken watch-only pattern:** When launching the replacement integration thread (`mcp:launch:38590...`), the parent prompt carried forward the `watch_pull_request`-only restriction even after four earlier silent drops, leaving the new thread with no event-driven merge wakeup path and guaranteeing a stall on its first merge (`#1140`).
3. **Repository hot-file conflicts and `selfScope` full-suite fan-out starving the Merge Train:** Per-PR `pubspec.yaml` version bumps and shared `assets/changelog/{en,nb}.md` edits forced every queued feature PR into `CONFLICTING` state on each `develop` advance (`0` speculative merge-train slots in `plan_train`), invalidated `scripts/ci/already_tested.sh` reuse, and triggered full ~2,489-test suites (10–14 minutes per PR) on every rebase.
4. **Workflow concurrency, unstacked branches, and Dependabot churn:** Draft-to-ready toggles serialized two full `Pull Request` runs (~10 extra minutes per PR), unstacked dependent branches (`#1148` and `#1153` on pre-`#1150`/`#1151` `develop`) turned rebases into manual semantic reconciliations, and Dependabot `#1117` burned 10+ deterministic failing CI runs across `develop` advances before closure.

---

## 2. T3 Code harness and orchestration findings

These findings are defects or missing capabilities in the T3 Code orchestration harness and launch prompts, independent of FoodSavr repository code or GitHub Actions workflows.

### 2.1 Confirmed bug: `watch_pull_request` drops silently on `MERGED` without waking the watching thread

The PR watcher failed to deliver a terminal wakeup on merge six consecutive times across PRs `#1152`, `#1143`, `#1144`, `#1147`, `#1155`, and `#1140`:

- PR `#1147` merged at `2026-12-27T18:58:06Z`, yet the orchestrator thread sat idle for 62 minutes until manually nudged at `20:00Z`.
- PR `#1140` merged at `2026-12-27T20:20:15Z`, stranding the newly launched integration thread `mcp:launch:38590...` in `status: completed` with four open PRs still queued.
- On every affected PR, a subsequent `unwatch_pull_request` call returned `wasWatching: false`, confirming that T3 Code cleared the watch upon observing the merge transition without delivering a terminal event to the thread.
- The watcher successfully woke the thread on intermediate events such as CI check failures (`#1144`), advisory bot comments (`#1152`), and checks passing when polled before merge (`#1146`), but never on `MERGED`.
- Because `<pull_request_linking>` forbids timers and polling (`schedule`, `sleep`, `gh --watch`), any dropped `MERGED` notification permanently stalls a serial integration orchestrator until external human intervention.

### 2.2 Empirical timing proof: poll-window race versus Merge Gate's 19–23s auto-merge window

Comparing check-completion timestamps against merge timestamps across seven consecutive watched PRs isolates the exact race condition. Merge Gate auto-merges every passing PR within 19–23 seconds of the final required check completing, leaving a sub-25-second window for T3 Code's poller to observe `checks passed` before the PR transitions to `MERGED`:

| PR | Last check completed (UTC) | Merged at (UTC) | Merge Gate lag | Watcher woke thread? |
| --- | ---: | ---: | ---: | --- |
| `#1146` | `17:08:07Z` | `17:08:30Z` | `23s` | Yes (`All 10 required checks passed` polled inside the 23s window before merge) |
| `#1152` | `17:21:54Z` | `17:22:15Z` | `21s` | No (dropped silently on `MERGED`; `wasWatching: false`) |
| `#1143` | `18:06:08Z` | `18:06:30Z` | `22s` | No (dropped silently on `MERGED`; `wasWatching: false`) |
| `#1144` | `18:39:52Z` | `18:40:12Z` | `20s` | No (dropped silently on `MERGED`; `wasWatching: false`) |
| `#1147` | `18:57:45Z` | `18:58:06Z` | `21s` | No (dropped silently on `MERGED`; idle 62m until manual nudge) |
| `#1155` | `20:14:32Z` | `20:14:51Z` | `19s` | No (dropped silently on `MERGED`; `wasWatching: false`) |
| `#1140` | `20:19:53Z` | `20:20:15Z` | `22s` | No (dropped silently on `MERGED`; stalled `mcp:launch:38590...` after Run #1) |

In all six failures (`#1152`, `#1143`, `#1144`, `#1147`, `#1155`, `#1140`), the poller's next tick landed after Merge Gate had already closed the PR as `MERGED`. Only `#1146` woke its watching thread, and only because a poll tick happened to land inside the 23-second window before Merge Gate merged it.

### 2.3 Postmortem: why `mcp:launch:38590...` stopped for no visible reason

The newly launched integration thread `Integrate all open PRs into develop` (`mcp:launch:38590cbcffd891104ce07c8f03a79662d514c6862ae7fb8f2653fe988ddf4039`) appeared to stop silently after finishing a single turn despite four PRs remaining open. Timeline reconstruction shows three concrete causes:

1. **Run #1 executed cleanly (`20:03:49Z`–`20:06:46Z`):** The thread linked all six open PRs, diagnosed and closed Dependabot PR `#1117` with `@dependabot ignore this patch version` after CI run `52156488628` confirmed `build_runner >=2.16.2` is unsatisfiable against Flutter `3.47.6`'s SDK-pinned `matcher 0.12.20` and `test_api 0.7.12`, dispatched and verified `#1140`'s single-push rebase (`e6bc8776`, `96/96` tests passing), called `watch_pull_request` on `#1140`, and ended its turn as instructed.
2. **Silent `MERGED` drop stranded the thread after `#1140` merged:** When `#1140` passed CI at `20:19:53Z` and auto-merged 22 seconds later at `20:20:15Z` (`b90a53b9`), T3 Code's PR watcher missed the 22-second `checks passed` window, observed `state: MERGED`, cleared the watch silently, and never triggered Run #2. From the user's perspective, the thread sat permanently in `status: completed` with no error and four PRs still open.
3. **Orchestration prompt defect (compound factor):** The parent's initial launch prompt repeated the `watch_pull_request`-only instruction ("never use `sleep`, loops, `gh --watch`, or `schedule`") even after observing four earlier silent drops, without equipping the new thread with an event-driven merge listener to survive a dropped watcher transition.

### 2.4 Confirmed bug: duplicate wakeups on identical PR comments

On PR `#1152`, T3 Code delivered the exact same `repowise-bot` comment notification twice (`#issuecomment-8124359670`). The duplicate delivery consumed extra orchestrator turns without adding new state, while the same watch still missed the subsequent `MERGED` transition.

### 2.5 Worktree branch locks left behind by canceled or failed threads

When a delegated thread was canceled or failed, its worktree remained checked out on its branch. A canceled thread worktree held `t3/list-row-query-support`, which prevented the replacement thread for PR `#1140` from checking out that branch locally. The replacement thread had to operate on a different local branch (`t3/finish-pr-1122-row-criteria`) and push via an explicit refspec (`HEAD:t3/list-row-query-support`).

### 2.6 No guardrail against root-checkout edits

An earlier session running in the default repository checkout left 17 modified and untracked files on `develop` while parallel worktrees advanced. Without a harness-level warning or guardrail discouraging source edits on the root checkout when worktree orchestration is active, dirty root state silently accumulates and interferes with local verification or later sessions.

### 2.7 No event filtering on `watch_pull_request`

`watch_pull_request` wakes the watching thread for every comment or event with uniform priority. Advisory bot comments wake the orchestrator identically to required-check failures, review rejections, or terminal state transitions, creating turn churn during active integration queues.

### 2.8 Thread and worktree visibility gaps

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

### 3.3 Positive natural experiment: PR `#1155` + PR `#1140` prove sub-minute automated rebases without hot-file conflicts

A natural experiment during the same evening directly validated that removing hot-file conflicts restores automated rebasing and CI check reuse:

1. Report PR `#1155` touched only `reports/*.md` and made no edits to `pubspec.yaml` or `assets/changelog/*`. It merged into `develop` at `20:14:51Z` while `#1140` was mid-CI in run `52164314508` (`20:06:24Z`–`20:18:34Z`).
2. Because `#1155` introduced no conflicts against `#1140`, Merge Gate automatically rebased `#1140` onto `develop` at `20:19:06Z` with zero human or agent intervention.
3. On the rebased commit, `scripts/ci/already_tested.sh` reused `#1140`'s green checks in **47 seconds** (run `52165848118`, `20:19:06Z`–`20:19:53Z`), and Merge Gate auto-merged `#1140` at `20:20:15Z`.

This end-to-end result confirms that the repository's automated rebase and check-reuse machinery works as designed once per-PR edits to `pubspec.yaml` and shared `assets/changelog/*` files are eliminated, enabling sub-minute automated rebases and unlocking the speculative merge train.

### 3.4 Local environment and test-selection traps

Three local verification gaps added avoidable CI retries and manual cleanup during rebases:

- **Targeted local tests missed cross-view regressions:** PR `#1144` passed `app_breadcrumbs_test.dart` locally but failed `test/views/catalog_review_queue_view_test.dart:165` in CI run `52150644294`, costing an additional 12-minute CI cycle because relational test selection was not run before push.
- **Local SDK drift dirtied `pubspec.lock`:** Running local `flutter test` or `flutter pub get` modified `pubspec.lock` entries (`test`, `test_api`, `test_core`), requiring repeated `git checkout -- pubspec.lock` resets to keep commits clean.
- **Python bytecode files crashed Dart repo-scan tests:** Running Python helper scripts without `PYTHONDONTWRITEBYTECODE=1` left `scripts/**/__pycache__/*.pyc` files in the tree. `test/features/third_party_integration/rema_client_removed_test.dart` walks `scripts/` recursively and calls `entity.readAsStringSync()` without skipping binary `.pyc` files or `__pycache__` directories, failing on UTF-8 decode.

### 3.5 Dependabot PR `#1117` CI failure storm on every `develop` push

Dependabot PR `#1117` (`build_runner 2.16.2+1`) failed `flutter pub get` deterministically because `build_runner >=2.16.2` is unsatisfiable against Flutter `3.47.6`'s SDK-pinned `matcher 0.12.20` and `test_api 0.7.12` (confirmed in run `52156488628`, which advised `flutter pub add dev:build_runner:^2.16.1`). Before `#1117` was closed in Run #1 with `@dependabot ignore this patch version`, Dependabot and gate activity triggered 10+ failing CI runs (`52144521108` through `52156488628`) across the day as `develop` advanced, consuming runner capacity and creating alert noise.

### 3.6 Unstacked parallel branches with semantic overlap

PRs `#1148` and `#1153` were implemented directly against pre-`#1150`/`#1151` `develop` instead of being stacked on their prerequisites or deferred. When `#1150` and `#1151` progressed, `#1148` and `#1153` accumulated structural overlap around `ModeFab`, `ShowModeButtonSettings`, and the single-page `SettingsView`, turning routine rebases into manual semantic reconciliations.

---

## 4. Prioritized recommendations

Recommendations are separated by ownership boundary and prioritized as `P0` (unblocks stalls and queue throughput immediately), `P1` (eliminates recurring wasted CI/orchestrator cycles), and `P2` (hardens ergonomics and developer/agent velocity).

### 4.1 T3 Code harness and orchestration

These changes target the T3 Code runtime, PR watcher subsystem, orchestrator launch prompts, and worktree lifecycle manager.

| Priority | Recommendation | Target component | Expected impact |
| --- | --- | --- | --- |
| `P0` | Emit a guaranteed terminal wakeup on `MERGED` and `CLOSED` transitions before clearing the watch record in `watch_pull_request`, and persist delivery acknowledgment so terminal events cannot be dropped silently. | T3 Code PR watcher (`watch_pull_request`) | Eliminates indefinite orchestrator stalls after fast PR merges (prevented 6 stalls including the 62-minute idle period on `#1147` and the Run #1 stall of `mcp:launch:38590...` on `#1140`). |
| `P0` | Until the T3 Code watcher bug is fixed, deploy the verified `gh event listen` workaround in all integration orchestrator prompts instead of watch-only instructions. | Integration orchestrator prompts and skills | Guarantees event-driven wakeup on `MERGED` / `CLOSED` with zero polling and removes the silent-drop deadlock immediately. |
| `P1` | Deduplicate PR watch comment wakeups by `(commentId, updatedAt)` and add optional trigger filters (for example, suppressing non-blocking bot comments while always delivering check failures, review decisions, and terminal states). | T3 Code PR watcher (`watch_pull_request`) | Stops duplicate-turn churn (such as `#1152` `#issuecomment-8124359670`) and reduces noise from advisory bot comments. |
| `P1` | Auto-prune worktrees or detach `HEAD` when a delegated thread is canceled or fails; add an optional guardrail warning or blocking direct source edits on the root project checkout when worktrees are active. | T3 Code worktree manager and checkout guardrails | Prevents stale branch locks (such as `t3/list-row-query-support` on `#1140`) and avoids dirtying the root `develop` checkout. |
| `P2` | Populate `worktreePath` reliably in `t3_thread_list` for active delegated worktrees and emit a lightweight ready signal once `t3_thread_launch` finishes worktree provisioning. | T3 Code thread registry (`t3_thread_list`, `t3_thread_launch`) | Improves multi-agent observability and removes ambiguity around threads stuck in `status: "preparing"`. |

#### Verified immediate workaround (orchestration)

Until `watch_pull_request` delivers guaranteed `MERGED` and `CLOSED` wakeups, pair `watch_pull_request` (for UI state and CI failure wakeups) with a single event-driven background GitHub CloudEvent listener:

1. Call `watch_pull_request` on the active PR so the UI tracks it and CI failures still wake the thread.
2. Launch one background command using GitHub's CloudEvent push stream (zero polling):

   ```bash
   gh event listen --resource <PR_URL> --event com.github.pull_request.state.changed.v1 --timeout 25m
   ```

3. Run one `gh pr view <PR_URL> --json state,mergeStateStatus,headRefOid` check immediately after attaching the listener to cover any merge or close event that fired before the stream attached.

This command is confirmed working in this environment: it prints `Listening for events.`, wakes immediately when the PR state changes, and exits with status `8` on timeout so the orchestrator can re-check state without polling loops or timers.

### 4.2 FoodSavr repository and CI infrastructure

These changes target FoodSavr scripts, GitHub Actions workflows, test guards, and queue discipline.

| Priority | Recommendation | Target files / components | Expected impact |
| --- | --- | --- | --- |
| `P0` | Teach `scripts/ci/select_tests.dart`, `scripts/ci/local_ci.py`, and `scripts/ci/already_tested.sh` to ignore `version:`-only hunks in `pubspec.yaml` (mirroring `scripts/ci/dep_impact.py`), and move `pubspec.yaml` version bumps out of individual feature PRs to merge time or release cut. | `scripts/ci/select_tests.dart`, `scripts/ci/local_ci.py`, `scripts/ci/already_tested.sh`, release/versioning workflow | Restores incremental relational test selection and CI reuse across rebases, cutting routine rebase verification from 10–14 min full suites back to sub-minute check reuse (as proven by `#1155` + `#1140`'s 47-second run `52165848118`). |
| `P0` | Replace direct edits to shared `assets/changelog/en.md` and `assets/changelog/nb.md` with per-PR changelog fragment files compiled post-merge (or at release cut). | `assets/changelog/en.md`, `assets/changelog/nb.md`, changelog assembly script, `scripts/github/merge_gate.py` | Keeps parallel feature PRs in `CLEAN` or `BEHIND` state instead of `CONFLICTING`, enabling automated rebases and unlocking `plan_train` speculative merge-train batching in `scripts/github/merge_gate.py`. |
| `P1` | Skip draft/ready toggling on single-push rebases, and update `.github/workflows/pull-request.yml` so a `ready_for_review` event on the same `head.sha` starts `Validation` without blocking behind an in-progress draft `Check & Test` run. | `.github/workflows/pull-request.yml`, agent rebase/PR conventions | Eliminates serialized double workflow runs (~10 min saved per affected PR as seen on `#1143`, `#1146`, and `#1147`). |
| `P1` | Quarantine or close future Dependabot PRs that fail `flutter pub get` (as done for `#1117` via `@dependabot ignore this patch version`) and disable automatic Dependabot rebases in favor of `scripts/github/merge_gate.py`, which skips red heads. | `.github/dependabot.yml`, `scripts/github/merge_gate.py` | Stops 10+ wasted CI runs per day whenever `develop` advances past a broken dependency constraint. |
| `P2` | Run `dart run scripts/ci/select_tests.dart origin/develop` locally before pushing; update `test/features/third_party_integration/rema_client_removed_test.dart` to skip `__pycache__` and `*.pyc` files and export `PYTHONDONTWRITEBYTECODE=1` in `Makefile` and hooks; align the local Flutter SDK or default local test commands to `--no-pub`; stack semantically dependent feature branches (`#1148`, `#1153` on `#1150`/`#1151`). | `test/features/third_party_integration/rema_client_removed_test.dart`, `Makefile`, `.githooks/` or local hook scripts, queue planning workflow | Catches cross-view regressions locally (such as `#1144`), eliminates `.pyc` test crashes and `pubspec.lock` churn, and prevents manual semantic rebase conflicts. |
