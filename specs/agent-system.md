# Agent System

Canonical specification for **using** and **managing** FoodSavr's single-control-plane agent system across local terminals, T3 Code threads, and GitHub Actions runners.

## 1. System Overview & Control Plane

One agent controller, `scripts/agents/agentctl`, governs workflows, policies, routing, skills, and traceability across all execution environments:

- **Shared instructions**: `AGENTS.md` is the only authored always-loaded context (`CLAUDE.md` and `GEMINI.md` are symlinks to it). Harness-local instruction files (`.grok/rules/`, `.cursorrules`, divergent `GROK.md`, and similar) are rejected by `skills check`.
- **Canonical skills**: `.agents/skills/` is the single source of truth; never author under `.claude/`, `.grok/`, `.vibe/`, `.gemini/`, or `.cursor/`. `scripts/agents/agentctl skills sync` generates `.claude/skills/`, `.grok/skills/`, and `.vibe/skills/` as one symlink to `.agents/skills/` each, plus `.gemini/skills/` and `.gemini/commands/` projections, verified in CI by `scripts/agents/agentctl skills check`. The check also rejects harness-local skill or instruction trees, unknown chain targets, unmentioned chains, and cycles; the catalog renders the graph (rules: `.agents/skills/writing-for-agents/SKILL-MECHANICS.md#chaining`). Harness trees may also hold listed runtime configs: `.gemini/policies` is a permitted harness tree, a user-level Gemini CLI runtime config directory (tool permission rules) symlinked into worktrees by `scripts/link_local_files.sh` and allow-listed in `HARNESS_TREES` alongside `.gemini/config.yaml` and `.gemini/settings.json` (#972, #987); the contract behind #64 (ignored files needed for functionality are symlinked) is preserved.
- **Execution boundary**: [ADR 0003](decisions/0003-autonomous-execution-boundary.md) authorizes autonomous execution of revertable actions (task branches, PRs, focused CI fixes) while requiring explicit owner approval for protected-branch pushes outside the merge gate, deployments, secrets, and one-way doors. [ADR 0012](decisions/0012-pre-production-risk-bypass.md) lifts the human-merge and non-production stop conditions while the `RISK_BYPASS` switch is active; the merge gate enforces the bypass directly ([ADR 0012 § Gate](decisions/0012-pre-production-risk-bypass.md#gate)), and `integration-flow` and `pr-integrate` defer to it.

## 2. Using the Agent System

### 2.1 Session traceability

Every agent commit carries an `Agent-Session: <harness>:<id>` trailer (#271, #277). Cursor sessions are detected from `CURSOR_CONVERSATION_ID` and recorded as `cursor:<id>`. The `prepare-commit-msg` hook (`make hooks`) detects the harness and writes that line with `git interpret-trailers`; an agent session fails the commit, including amend, when the trailer cannot be written. `git interpret-trailers --parse` is what `agentctl check-pr` reads, so a mid-body mention does not count. CI runs the base branch's `scripts/agents/agentctl`, not the PR's copy. `agentctl check-push` (the pre-push hook and `make push`) rejects a trailer-less tip while an agent session is active, which covers a clone that never installed hooks. Bot commits and a PR body line `Agent-Session: none (human)` stay exempt. `agentctl check-pr` also fails an agent PR whose body does not follow `.github/PULL_REQUEST_TEMPLATE.md`, whatever the harness (#938): missing or empty `Summary`, `Evidence` or `Merge danger` (`**Door:**`, `**Blast Radius:**`), a missing `Closes: #N` or `**Model-Used:**` (exact model ID), or any removed section or field (`Contribution Checklist`, `Proof of Experience`, `Summary of AI-generated content`, `What does this PR do?`, `Authored-By`, or a body `Harness:` / session-id `Agent-Session:` line — the commits' trailer already carries the session, so the body repeats nothing but `Model-Used`). The `pr` skill fills `**Model-Used:**` from `agentctl sessions current` (`session.model`) / `AGENT_MODEL`. Session registration records that model in disposable `.agents/state/sessions.jsonl` so `agentctl trace` can answer which model wrote the work. List commits for a session with `agentctl sessions commits <harness>:<id>`.

Keep sessions stateless by recording why a change exists in its commit, issue, PR or spec. Use Repowise for repository code, decisions and history. Use Git trailers and GitHub PR commits, closing-issue links and workflow metadata for delivery provenance. Use harness history for liveness, end times and work without a commit. Report unavailable evidence when those sources lack it.

The repository ledger, session index and per-event records are frozen (#665, superseding #579). Deprecated `agentctl context` and `trace` retain historical reads and derive current links from Git and, with `--online`, GitHub. [Existing archive pointers](../.agents/sessions/README.md#transcript-archive-278) remain readable. The health report tracks runner activity from runtime results. Session completion has no automatic archive action.

Workflow result JSON, per-run `events.jsonl` and provenance artifacts are runtime evidence. They live in disposable runner state or Actions artifacts. The review history and spec sync ledger serve independent purposes.

### 2.2 Declarative Workflows & Model Routing

Workflows live in `.agents/workflows/` and are validated against `.agents/workflows/schema.json`:

- `repository-health.json` — read-only repository audit (used in CI dry-run validation).
- `implement-issue.json` — isolated worktree patch generation (`filesystem: workspace-write`, `network: none`, `git: read-only`, `github: none`) under `.agents/policies/agent-implement.json`.
- `integrate-pr.json` — read-only assessment of a readied PR's author trust, door risk, check rollup, review blockers, and owner-merge rules before the merge gate takes it.
- `agent-audit.json` — read-only ranking of the nightly audit's aggregate metrics into findings (see Nightly agent-system audit).

Common operator commands:

```sh
scripts/agents/agentctl workflow validate .agents/workflows/<name>.json
scripts/agents/agentctl workflow plan .agents/workflows/<name>.json
scripts/agents/agentctl workflow run .agents/workflows/<name>.json [--execute --provider auto]
scripts/agents/agentctl router status
scripts/agents/agentctl router matrix
```

`make agent-usage` and executing workflows share a one-minute quota cache. A run filters for policy-safe providers, skips exhausted subscriptions, and prefers measured headroom. API-key providers follow measured subscriptions, and failed probes leave quota unknown. The work type and requested tier select a model on the chosen provider. Explicit provider selection still checks exhaustion.

`.agents/runners/router.json` defines model routing. The local deterministic router is the default. An enabled OpenAI-compatible decision endpoint can resolve a route when quota does not establish a preferred provider, subject to the workflow network policy. HTTP 401, 402, or 429 disables the remote router for the rest of the run and uses local routing. When no provider can execute a step, the run records a manual handoff and stops.

CI runs `repository-health.json` without `--execute`, which normally reports `planned`. The step passes on `planned` or `succeeded` with exit code 0. `unavailable` raises a notice and does not pass, because health is unverified. Every other outcome, including `failed` or unreadable output, raises an error.

Run `make agent-status` for service health, one recovery action per degraded component, quotas, and recent activity. Use `scripts/agents/agentctl status -o json` for automation or `--offline` to skip remote probes. `observability/audit` reports freshness from the latest published snapshot on `agent-audit-history` and the scheduled `Agent Ops: audit` run (`deferred`, `stale`, `failed`, `disabled`, `unknown`, or healthy; `ForkDisabled` on forks). `observability/fault-intake` derives polling health from the scheduled poll and its executed work, including WIF authentication failure. `delivery/promote-channels` surfaces a red required daily `Pull Request` validation even when the promotion run itself succeeded; when an open repair PR already addresses the open `<!-- daily-ci-failure -->` alert issue, it reports `Degraded` (`RepairInProgress`, `revertable` / `[agent]`) with the repair PR link instead of `Failed` (#595). `agentctl doctor` (and `status`) also flags a `chpwd` hook or `ls`/`cd` alias that can block on stdin (#648).

Each remediation declares an action class: `revertable`, `billing`, `secret`, `deploy`, `one-way`, or `protected-write`. `revertable` maps to `[agent]`; every other class maps to `[owner]` ([ADR 0003](decisions/0003-autonomous-execution-boundary.md)). The mapping is a single table in `scripts/agents/system_status.py` (`ACTION_CLASS_OWNER`), not per-component `owner=` arguments. A component whose steps mix agent and owner work lists the next agent step as `[agent]`. Once only owner steps remain, it lists one short owner command (for example `make session-archive` when `observability/transcript-archive` is only missing the billing link). Orphaned-workflow cleanup is `scripts/agents/agentctl workflow disable-orphaned --apply`.

### 2.3 Local Verification & Pre-Push Gate

- Install the pre-push hook once per clone with `make hooks`. It runs only fast, change-scoped static checks ([ci-workflows.md](ci-workflows.md)); the suites run in PR CI. Run affected tests with `python3 scripts/ci/relevant_tests.py --run`, or the full changed-area mirror with `make ci-local`.
- Run `make check` before committing Dart/Flutter changes. Never bypass hooks with `--no-verify`.

### 2.4 Issue-to-PR Lifecycle & PR Readiness

1. **Automated implementation**. The `implement` operation of `.github/workflows/agent-ops.yml` checks for a model login and the agent GitHub App before scheduling implementation. With both configured, it executes `implement-issue.json` in an unprivileged job, verifies the exported patch, and hands it to a separate job that commits with `Agent-Session` and opens a PR. Issue labels select a documentation or refactoring route and request deep routing for security-sensitive work. The issue report presents an `unavailable` run with reason `quota-exhausted` as a pause, with the earliest reset when known, and marks any patch from that run as possibly partial. Only a run with status `succeeded` may open its PR ready for review (a verified healing fix with `AUTO_HEAL_MERGE`; #625); a PR from any other run (such as `unavailable` on a usage limit) stays a draft titled `(incomplete)` with an `<!-- agent-run: incomplete -->` body marker, which the merge gate refuses until a human or agent finishes the patch and deletes it (#516).
2. **Adaptive automated review**. One repository variable, `AGENT_REVIEW` (named in `.agents/system.json` `ciRunners.agentReviewVar`), picks whether automatic reviews run (#921, splitting `AUTO_REVIEW` from #594). Any value other than `false` (case-insensitive) is **on**: PR events run automatic reviews and the merge gate requires a head-bound attestation at the required tier while it merges. Unset, empty or `false` is **off**: no automatic review runs and the gate merges without an attestation requirement (3.1). One resolver (`agent_review_state` in `scripts/github/merge_gate.py`) serves the gate and `agentctl status`, whose `merge-gate` row reports `agent-review=on|off`; the workflows use the matching expression. The owner switches with `make agent-review-switch MODE=on|off`. In either state, request a review with a trusted `@foodsavr-agent review` PR comment (OWNER/MEMBER/COLLABORATOR), dispatch `make agent-review PR=<number>`; a human `APPROVED` review does not satisfy the gate (#625). The `review` operation of `.github/workflows/agent-ops.yml` classifies the PR and selects the highest executable tier up to the requested tier. A model approval requires `VERDICT: APPROVE` from the verification step. The model reviews only the inline PR context (the job never checks out PR code); when that context is truncated, an approval is recorded as `commented` (`diff-truncated`), so a human merges the PR. When model execution is unavailable, the workflow records a deterministic `fast` policy review. Empty, non-JSON or nonzero runner output counts as a failed attempt, and the next provider is tried. When usage limits are the only cause of a skip, the `skipped` attestation carries reason `quota-exhausted` and its summary gives the earliest reset when known; a hard failure carries no such reason. The merge gate names that wait apart from a stale review and re-dispatches the adaptive review on a later gate or scheduled run once usage shows headroom or a fallback provider remains on the route. Each fallback rebuilds the PR context for the provider that receives it. A provider with a prompt byte limit gets only that context, cut on a UTF-8 boundary with a truncation note and recorded as `diff_truncated`. The publisher submits a native GitHub COMMENT review on the reviewed commit as the agent GitHub App (`AGENT_APP_SLUG`), or as `github-actions[bot]` when the App is not configured or authored the PR (self-attestation is ignored). Each anchored blocker gets one diff thread with the trigger, consequence and validation criterion, and a one-line entry under "Changes to make" in the review summary. Advisory and unanchored findings stay in the summary. Reply in the thread with the fix SHA and focused check result, or a counterexample and evidence. Resolve after verifying the criterion on the updated head; leave disputed findings open. The trusted review marker binds the approval to the PR and head SHA and records the requested tier, executed tier, and any capacity cap. The `human` tier is `owner merge`: no review or approval satisfies it, and the owner merges the PR directly (3.1). The write-enabled job posts the attestation and separately records the outcome on the `agent-review-history` branch. History supports tier learning.
3. **PR readiness signal**: `.github/workflows/merge-gate.yml` triggers `dispatch` on `opened` (when `!draft`) and `ready_for_review` for same-repository branches (forks are ignored), and also wakes when `"Agent review"` completes, reconciling the serialized gate on `main` and reporting each ready PR (`merge`, `blocked`, `owner merge`, `paused`, or `untrusted`). No label is read (#625).
4. **Auto-integration of ready PRs**: marking a PR ready for review hands it to `scripts/github/merge_gate.py` ([ADR 0006](decisions/0006-automated-integration-of-revertable-changes.md)); there is no opt-in label (#625). Its body's `**Door:**` and `**Blast Radius:**` (`low`, `medium` or `high`) fields and the files it touches declare its merge path when it is created. Before resuming manual work, convert the PR to draft and fetch because the gate may have rebased it. Every non-draft PR runs `Validation`, whatever the switches. A PR matching an owner-merge rule (3.1) is `owner merge`: the gate keeps it rebased and validated and names the remaining blocker, and the owner merges it. While the ADR 0012 switch (`RISK_BYPASS`) is active, the owner-merge holds at or below its named severity do not hold unless a kept hold applies ([ADR 0012 § Gate](decisions/0012-pre-production-risk-bypass.md#gate)); the gate then merges the PR with an audit comment.
5. **Green CI before any merge** (#635): a PR head is ready only when every blocking check in `.github/check-classes.json` has finished `success`, `skipped` or `neutral`; third-party and advisory checks are ignored even while pending ([CI & Workflows § Green CI](ci-workflows.md#green-ci)). Every merge path applies this one rule: the merge gate on the live head right before merging, and agents through `python3 scripts/github/checks.py ready <PR>` before `gh pr merge --match-head-commit <SHA>` or native auto-merge. A failed GitGuardian check never blocks; the gate opens or updates a `risk/security` issue with the secret group and rotation command. `agentctl status` reports red long-lived branches as `delivery/branch-ci`.

### 2.5 Issue completion (ignore GitHub checkboxes)

GitHub issue task-list checkboxes (`- [ ]` / `- [x]`) may remain in issue bodies for humans. Agents and automation **ignore** checkbox state. Judge completion from issue/PR state, linked children, and numbered acceptance criteria (#1063). New agent-authored issue bodies use numbered acceptance criteria, not `- [ ]`. An epic child that is closed is done even when its parent still shows an unchecked box for it.

## 3. Managing the Agent System

### 3.1 Trusted-Author Auto-Merge & Adaptive Review Policy

Auto-merging of ready PRs (Dependabot patch and minor bumps included) in `scripts/github/merge_gate.py` enforces **trusted-author-only** eligibility (`is_trusted_author`) and, while `AGENT_REVIEW` is on, **head-bound adaptive review tier compliance** (`scripts/github/pr_review.py`):

- **Denied**: Cross-repo fork PRs (`isCrossRepository`), draft PRs, unknown authors, non-collaborator associations (`NONE`, `CONTRIBUTOR`, `FIRST_TIME_CONTRIBUTOR`, `FIRST_TIMER`, `MANNEQUIN`), unallowlisted bots, truncated review threads (`reviewThreads.pageInfo.hasNextPage`), and — while `AGENT_REVIEW` is on — PRs lacking an approval for the exact `headRefOid` at the required tier or with a capacity cap attested by the review publisher (`github-actions[bot]` or the `AGENT_APP_SLUG` App bot). Unresolved review threads and requested changes block too.
- **Owner merge** (#625): the rules are data in [.agents/reviews/owner-merge.json](../.agents/reviews/owner-merge.json), loaded once by `scripts/github/pr_review.py` (`classify_pr`), whose classification the gate and `make pr-merge` use. A PR matching any rule — `**Door:** one-way` or `door/one-way`, `risk/security`, a file under the security paths, `**Blast Radius:** high`, the `security-secrets`, `schema-data-model` or `dependabot-major` risk signature (computed from files outside the security paths, never from labels), or the `human` review tier — is reported as `owner merge` and never merged by the gate; the owner merges it directly. No code path waits for or reads an owner `APPROVED` review. Each rule carries an estimated blast-radius severity (`low`, `medium`, `high`; `all` is the ceiling that accepts everything); rules at or above the active ADR 0012 ceiling (`RISK_BYPASS=<severity>;<until-date>`) do not hold while the switch is active and no kept hold applies ([ADR 0012 § Gate](decisions/0012-pre-production-risk-bypass.md#gate)); the gate's kept structural holds lift only at `all`. The gate still rebases an otherwise ready owner-merge PR (never across a running review, and only when no normal PR is behind or in flight) and names its remaining blocker (owner decision, 2026-12-08).
- **Integration switches** (#921, ADR 0008 amendment of 2026-12-19): `AUTO_MERGE` owns gate integration — unset, empty or `false` (any case) is off: the gate merges, rebases and speculates nothing and reports each ready PR as `paused`; the owner merges directly. Switching it off is how to pause merging. While the ADR 0012 switch (`RISK_BYPASS`) is active, an unset `AUTO_MERGE` defaults on, so an explicit `AUTO_MERGE=false` is the emergency pause and the gate flags that mismatch; `agentctl status` reports `auto-merge=on|off|defaulted-on`. `AGENT_REVIEW` owns automatic reviews and the attestation requirement: with it off the gate merges green eligible PRs without an agent-review attestation, still enforcing green CI, resolved threads, no requested changes and unlifted owner-merge holds. GitHub native auto-merge enforces only the ruleset (required checks), none of the gate blockers, so its user checks them.
- **Allowed human authors**: Non-fork PRs opened by the repository owner (`OWNER`) or trusted repository maintainers (`MEMBER`, `COLLABORATOR`).
- **Allowed bots**: `dependabot[bot]`, `github-actions[bot]`, and an optional agent GitHub App slug configured via repository variable `AGENT_APP_SLUG` (or `--trusted-bot`).
- **Adaptive review tiers**:
  - `exempt`: trusted `dependabot[bot]` minor/patch bumps with green CI and no incident history sharing files, or both an area and a risk signature, with the PR.
  - `fast`: small, localized low-risk changes (docs, tests, narrow non-critical files) — Standards axis (`gemini-3.8-flash`, `claude-haiku-5-5`).
  - `balanced`: moderate single-area code changes — Standards + Spec axes (`gemini-4-neon`, `claude-sonnet-5-5`, `mistral-large-3`).
  - `deep`: dual-axis Standards + Spec deep review (`gpt-6.2-sol`, `claude-opus-5-5`, `gemini-4-argon`, `gemini-4-hydrogen`) for multi-area changes, `.github/workflows/`, `.agents/policies/`, `.agents/runners/`, `scripts/github/`, `scripts/agents/`, `scripts/secrets/`, `scripts/human/`, schema/ADR/data-model changes, Dependabot major bumps, or large diffs.
  - `human`: `**Door:** one-way`, untrusted authors, forks, `review/human`-style labels, truncated file lists, or PRs escalated from a prior `deep`-tier incident — `owner merge`: no review satisfies it, and the owner merges the PR. Changes under `.agents/reviews/` and `.agents/workflows/` are critical paths (`deep` at least).

### 3.2 Outcome History, Incident Investigation & Bisect Learning

`scripts/github/pr_review.py` and `.agents/reviews/history.jsonl` (strict single-line UTF-8 JSONL validated by `scripts/agents/check_logs.py`) form a closed-loop learning system when post-merge regressions occur:

- **History-driven escalation**: `classify` inspects prior `incident` records in `.agents/reviews/history.jsonl` sharing a changed file path, or both a functional area and a risk signature, with the PR. If a cheaper tier (`exempt`, `fast`, `balanced`) previously missed a regression on those paths or areas, `required_tier` automatically escalates to `deep` (or `human` if `deep` missed it) and surfaces `recommended_static_checks`.
- **Incident investigation**: `python3 scripts/github/pr_review.py investigate [--range <A..B>] [--path <file_or_dir>] [--pr <N>]` correlates git commits and merge commits with `.agents/reviews/history.jsonl`, the session index, and the ledger (legacy files plus `.agents/events/`).
- **Dual-level bisect learning**: `python3 scripts/github/pr_review.py bisect-learn --good <rev> --bad <rev> --test-cmd "<cmd>"` runs `git bisect start --first-parent` to find the culprit merge commit and, when `--bisect-branch` is active (default) on a multi-parent merge, bisects `merge-base(P1, P2)..P2` to isolate the exact feature-branch commit. It maps the culprit to its PR and original `review_tier`, records `would_deeper_tier_catch` only when the owner supplies `--deeper-review-caught yes|no` (otherwise `null`, unknown), and appends an `incident` record to `.agents/reviews/history.jsonl`. The bisect runs in a throwaway worktree, never the caller's checkout, and fails instead of reporting the starting revision when git cannot conclude. The `incident` operation of `.github/workflows/agent-ops.yml` runs it on `workflow_dispatch` and persists the incident to the history branch. For standalone regression diagnosis, use the [git-bisect skill](../../.agents/skills/git-bisect/SKILL.md) and its [worktree-isolated script](../../scripts/git_bisect.py).

### 3.3 Runner Infrastructure Strategy (GitHub Actions Baseline)

FoodSavr uses **free GitHub Actions Linux runners** (`ubuntu-latest` / `ubuntu-24.04`) as the baseline CI and autonomous execution environment:

- Public repositories receive unlimited standard Linux minutes at `$0/month` recurring cost.
- Existing workflows natively support Flutter `3.47.6`, Dart code generation, Firebase Emulators, Playwright E2E, and `ubuntu-24.04` KVM Android emulators, plus two-job privilege isolation in the `implement` operation of `agent-ops.yml`.
- Cloud microVM sandboxes such as E2B (evaluated in #303: `$100` one-time Hobby credit with a 10 GiB disk / 1-hour runtime cap, `$150/month` Pro base + per-second usage, Linux-only) are **not** used as the primary runner; the one-time trial credit may optionally be used for isolated fork-PR verification or snapshot experiments without changing the baseline architecture.

### 3.4 Credentials, GitHub App & Human Setup

- All secrets are registered in `scripts/secrets/registry.toml` and managed exclusively via `scripts/secrets/rotate.py` (never raw `gh secret set` or manual `.env` edits).
- Owner-only interactive setup wizards live under `scripts/human/` and must be run by the human owner, never by agents:
  - `scripts/human/github/create-agent-app.sh` — provisions `AGENT_APP_ID`, `AGENT_APP_PRIVATE_KEY`, and repository variable `AGENT_APP_SLUG` (no `Workflows` permission so agent patches cannot alter CI; PRs/pushes made by the App trigger CI unlike `github.token`).
  - `scripts/human/agents/login-claude-runner.sh` / `scripts/human/agents/sync-codex-runner.sh` / `scripts/human/agents/sync-cursor-runner.sh` — configures harness logins (`CLAUDE_CODE_OAUTH_TOKEN`, `CODEX_AUTH_JSON_B64`, `CURSOR_AUTH_JSON_B64`).
  - `scripts/agents/install-ci-providers.sh` installs `cursor-agent` only when `CURSOR_AUTH_JSON_B64` is set and writes `~/.config/cursor/auth.json`. The CLI default store already reads that harness login.
  - The **Create the Release-Gate GitHub App** entry in `make human` provisions `RELEASE_GATE_APP_ID` and `RELEASE_GATE_APP_PRIVATE_KEY`. The App authenticates merge-gate integrations and release promotions (ADR 0008).

### 3.5 Remaining Integration Gaps (Spec-Ahead / Tracked)

Full hands-free PR integration tracks these open items (#303):

- **Live runner wakeups & single-writer lease (#256)**: inbound authenticated signaling so CI completion, PR readiness, or merge-gate rebases alert running T3 Code / local / Actions sessions without branch races.
- **Autonomous remediation dispatch**: dispatching a write-scoped agent repair workflow when `merge_gate.py` reports a ready PR blocked by merge conflicts, failing checks, or unresolved review threads.
- **Default-branch trailer enforcement (#277)**: pull requests already fail closed in the base-branch `agentctl check-pr` preflight and in `check-push`. The open remainder is a ruleset check on `main` (issue #277).
- **Central GCS transcript archiving (#278)**.

### 3.6 Agent telemetry

Telemetry records how agent work ran: time per operation, tokens, cost and usage-limit events. It holds redacted metadata only, never prompts, file contents or secrets.

- **Contracts** (ADR 0004): [record.schema.json](../.agents/telemetry/record.schema.json) defines one record per harness session, T3 Code thread or workflow run. [storage.schema.json](../.agents/telemetry/storage.schema.json) defines the sink in [storage.json](../.agents/telemetry/storage.json). Workflow results ([result.schema.json](../.agents/workflows/result.schema.json)) reuse the record's `operations` and `quota_events` shapes.
- **Collect**: `agentctl telemetry collect [--since 7d] [--source …]` reads the local harness stores and `agentctl` run results read-only. Every record passes schema validation and the secret scan before it is spooled to `.agents/state/telemetry/`. `--upload` sends new or changed records to the backend.
- **Store**: objects are one-record JSONL day partitions under `telemetry/v1/`. The default `branch` backend writes them to `origin/agent-review-history`, next to the review outcome history (§3.2). That history records how each PR was reviewed; telemetry records what the work cost. The `gcs` backend writes the same layout to the instance bucket (`.agents/instance.local.json`, `AGENT_TELEMETRY_BUCKET`), which keeps growing volume out of Git and suits a BigQuery external table. `local` writes to a directory.
- **Sync and project**: `agentctl telemetry sync [--since 30d]` pulls partitions into the spool. Both it and `agentctl knowledge rebuild` project the spool into the `telemetry_*` tables of the knowledge database ([schema.sql](../.agents/knowledge/schema.sql)) without network access.
- **Analyze**: `agentctl stats` reads those tables offline. It reports what changed and why, the compute and per-operation time split with token totals, and the 5h and weekly usage-limit impact. It takes `--since`, `--pr`, `--issue`, `--batch`, `--provider`, `--group-by` and `--format table|md|json`. A run counts once however many references it has, a child thread's time is not counted again in its parent, and a quota event seen by two sources counts once. With no matching data it exits 0 with a hint. `agentctl status` adds one last-24h line (`telemetry_24h` in JSON) when telemetry exists.

## Nightly agent-system audit

The `audit` operation of the [Agent Ops workflow](../../.github/workflows/agent-ops.yml) runs at midnight Europe/Oslo, following local daylight saving time. Dispatch it manually with `make agent-audit`.

### Inputs

The audit reads delivery from Git commit trailers, Actions run counts from GitHub, and review attestations from `agent-review-history`, and GitHub PR, timeline, workflow run, check and commit metadata.

### Gate

The audit window starts at the previous completed audit's cutoff. The first attempt starts with the preceding 24 hours. Set the repository variables `AUDIT_MIN_SESSIONS` and `AUDIT_MIN_MERGED_PRS` to change the defaults of 10 distinct session IDs on delivered commits or 5 merged PRs. Meeting either minimum completes the audit. Below both thresholds, the workflow records a deferred entry, exits successfully, and carries the same window forward. Dispatch with `force` to bypass the gate.

### Metrics

The collector measures PR flow and owner-wait labels, review outcomes and redispatches, CI outcomes and Maven 429 evidence, distinct sessions on delivered commits, Agent Ops run counts, and missing commit trailers. The first completed audit establishes the baseline. Delivery counts cover non-merge commits reachable from the audited checkout. Session end times and undelivered sessions require harness history. Workflow metadata gives run counts and conclusions. Provider-specific quota exhaustion requires a runtime artifact. Later audits report numeric deltas and classify prior findings as resolved, improving, unchanged, regressed, or not observed (the metric is absent from the window).

The behind count uses known PR heads and the merge predecessor. Later force pushes can make a historical head unavailable. The collector includes CI runs created from one day before the window when they complete inside the window. It counts PRs converted to draft (the merge hold, #625) from the PR timelines as `process.converted-to-draft`, including recently updated closed-unmerged PRs while keeping them out of merged-PR metrics. CI log availability is reported alongside matching signatures.

### Tuning experiments

Operational knobs are declared in [.agents/tuning.json](../.agents/tuning.json) with their candidate values (arms), rotation period, minimum samples per arm, and objective. While a knob's repository variable is unset or `explore`, its consumer follows the rotation in `scripts/github/tuning.py`; an integer pins it. Each completed audit stores one sample per PR merged while ready for review (the value in force at its merge and its objective, such as hours from the PR becoming ready for review, or its creation when opened ready, to merge) and reports per-arm sample counts and medians over all completed audits as `tuning.<knob>.<value>.*` metrics. `tuning.<knob>.best` names the winning arm once every arm has its minimum samples; pinning that value ends the experiment. `queue-hours-ready-v2` is readiness-based queue time; it is versioned separately from the earlier label-based `queue-hours` samples, which are excluded from the new objective. The first knob is `MERGE_TRAIN_DEPTH`.

### Model step

The [audit workflow definition](../../.agents/workflows/agent-audit.json) routes aggregate metrics, deltas, and previous findings through the quota-aware router. The model ranks up to five findings, cites metric IDs, and proposes a small fix with an acceptance check or owner decision. Claude requires a readable weekly quota snapshot below 85%. An unavailable model leaves the deterministic report and includes the known reset time.

### Outputs

The publisher posts the report on the pinned **Agent system audit log** issue. Findings that recur in consecutive completed audits and are unchanged or worse open or update one planner issue per primary metric. The collector holds read-only contents, actions, issues and pull-request permissions. The publisher uses issue write access and writes only the audit history ref with its contents permission.

### History

The workflow appends one snapshot per run to `audits/history.jsonl` on `agent-audit-history`. Each snapshot records the time window and disposition. Completed entries also record metrics, deltas, model status, and fingerprinted findings with recommendations.
