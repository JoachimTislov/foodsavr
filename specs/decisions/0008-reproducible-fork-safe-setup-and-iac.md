# ADR 0008: Reproducible, fork-safe setup, split IaC, and quota-aware direct harness routing

## Status

Accepted (explicit owner intent, November 22, 2026). Amends [ADR 0003](0003-autonomous-execution-boundary.md), [ADR 0005](0005-deployment-levels.md), [ADR 0006](0006-automated-integration-of-revertable-changes.md), and [ADR 0007](0007-develop-integration-branch-and-fast-forward-deploy.md). Channel names follow the November 23, 2026 amendment to ADR 0007: `develop → daily → weekly → stable`. Workflow files named in older drafts were consolidated on November 27, 2026 (#496); see [ci-workflows.md](../ci-workflows.md).

## Context

FoodSavr's operational state (GitHub rulesets, Actions variables, channel branches, labels, WIF bindings, secrets, and CI harness auth) grew across imperative bash scripts, committed upstream defaults (`JoachimTislov/foodsavr`, `my-foodsavr-store`), and write-only secrets. That created three problems:

1. **Drift and silent failures**: existing upstream config drifted from repository expectations (missing channel branches, ruleset drift, orphaned active workflows, `env.dart` not emitting `firebase_plan`).
2. **High contributor and fork friction**: non-owners cannot use upstream GitHub Secrets, bare `gh` commands target `upstream` after `gh repo fork`, enabling Actions triggers failing cron storms against upstream defaults, and fresh clones require manual scaffolding.
3. **Trust-boundary gaps**: broad WIF IAM conditions (`assertion.repository` only), `shell=True` secret sync, unblocked `risk/security` auto-merges, and static CI harness selection without quota awareness.

Our governing principle for repository operations is: **humans make decisions, agents make it possible**. Setup documentation and contracts must be agent-first (structured, deterministic) while remaining readable to humans, with zero custom free-text typing where auto-discovery works.

## Decision

### 1. Split Terraform into two independent roots

We manage declarative non-secret infrastructure in two separate Terraform roots with isolated state, providers, and permissions:

- **`infra/terraform/github/`** (repository-scoped, `integrations/github` only): manages split `github_repository_ruleset` resources, `github_repository_environment`, `github_actions_variable`, `github_actions_environment_variable`, singular `github_issue_label` resources (sourced from `.agents/github/labels.json`), and `github_branch_default`. Requires only `terraform` and `gh`.
- **`infra/terraform/gcp/`** (environment-scoped, `google-beta` only): manages GCP APIs, Firebase App Check, the Firestore `(default)` database (never destroyed), its rules release from `firestore.rules` and the indexes of `firestore.indexes.json`, the Google and Facebook sign-in providers, scoped Workload Identity Federation (WIF), billing budgets, and optional Blaze-only GCS buckets. Email/Password and Anonymous sign-in and the authorized domains of the Hosting sites are applied by `scripts/infra/firebase_config.py` from `apply.sh` (the Terraform resource needs billing to create and would replace domains added at runtime).

Local Terraform state (used on Firebase Spark and GitHub-only setups) must live outside git worktrees under `${XDG_STATE_HOME:-$HOME/.local/state}/foodsavr/terraform/<owner>/<repo>/<stack>/terraform.tfstate` so worktree deletion never destroys state. Terraform must never manage its own state bucket, destroy `github_repository`, manage moving channel branches with `prevent_destroy`, or overwrite live operational kill-switches (`FIREBASE_HOSTING_ENABLED`, `AUTO_HEAL_ENABLED`, `AUTO_HEAL_MERGE`, `AUTO_MERGE`, `AGENT_REVIEW`, `TELEMETRY_POLL_ENABLED`, `MONITOR_TARGET_URL`).

Tracked files hold no instance state (2026-11-26). Project ids, Hosting sites, web app ids, buckets, billing accounts and client options live only in GitHub Actions variables and secrets (CI), environment variables, and gitignored local state (`.agents/instance.local.json`, `.agents/state/`, `${XDG_STATE_HOME}`). `deploy/instance.yaml` keeps the shared ladder and environment shapes; every cloud environment is `provisioned: false` there. The levels CLI deep-merges the instance overlay over it: `DEPLOY_INSTANCE` (CI) or `deployInstance` in `.agents/instance.local.json`. `lib/firebase_options.dart` reads compile-time defines; setup writes them to `.agents/state/firebase.defines.json` (CI: `FIREBASE_DEFINES_<ENV>`). Workflows drop `github.repository == '<upstream>'` fallbacks; unset variables skip cleanly.

### 2. Separate untrusted author identity from trusted release-gate identity

We replace the manually rotated `MERGE_GATE_TOKEN` fine-grained PAT with a dedicated GitHub App while strictly separating author and integrator privileges:

- **`${OWNER}-${REPO}-agent`** (untrusted author, used by `agent-ops.yml` implement): holds `contents: write`, `pull_requests: write`, `issues: write`, and `metadata: read`. Must never hold `workflows: write`, `checks: write`, `actions: write`, or ruleset bypass.
- **`${OWNER}-${REPO}-release-gate`** (trusted integrator/promoter, used only by `merge-gate.yml` and `release.yml` promote on trusted default-branch checkouts): holds `contents: write`, `pull_requests: write`, `issues: write`, `workflows: write`, and `metadata: read`.

Release-branch rulesets must be split into two rulesets per ADR 0007: one enforcing `deletion`, `non_fast_forward`, and `required_linear_history` with **zero** bypass actors, and a second enforcing `pull_request` where only `${OWNER}-${REPO}-release-gate` (and repository admins) may bypass. `scripts/github/checks.py` must verify `checkSuite.app.slug == "github-actions"`, and `scripts/github/merge_gate.py` must treat owner-merge PRs (including edits under `infra/terraform/`, `.github/workflows/`, and `.agents/policies/`) as never auto-merged.

### 3. Scope WIF by branch, environment, and role

We split GCP WIF impersonation into two least-privilege service accounts on the same Workload Identity Pool:

- **`github-deploy-live`**: deployment permissions only, bound to `assertion.repository`, the active release branch (`stable`, or `develop` in `single` topology), and `assertion.environment == 'production'`. Live WIF variables are stored on the `production` GitHub Environment.
- **`github-telemetry-ro`**: read-only monitoring/Firestore/Auth viewer permissions for `ops-maintenance.yml` fault-intake and deployment-level poll.

### 4. Configurable release topologies (`RELEASE_TOPOLOGY`)

Release topology is selected during setup and stored in a GitHub Actions variable (`RELEASE_TOPOLOGY`):

- **`single`** (default for forks and personal setups): `develop` only; promote cleanly no-ops and deploy/build workflows trigger on `develop`.
- **`two-stage`**: `develop -> stable`; fast PR checks on `develop`, explicit or scheduled fast-forward promotion to `stable`.
- **`full-channels`** (upstream FoodSavr default): `develop -> daily -> weekly -> stable` per ADR 0007.

Missing channel branches are created idempotently via the GitHub Refs API during setup and never deleted automatically on topology downgrade. Private repositories on GitHub Free automatically disable ruleset provisioning (`enable_rulesets = false`) rather than failing `403`.

### 5. Secret boundaries and fork-safe configuration

- **Never put secret values in `terraform.tfstate` or LLM context**, except the sign-in provider secrets below. Stateless `scripts/secrets/rotate.py` (using declarative `sync_file` + `encode` instead of `shell=True`, explicit `--repo`, and interactive TTY confirmation) pushes secret values directly to GitHub Secrets.
- **Keep `FIRESTORE_RULES_B64` and `FIREBASE_OPTIONS_B64` out of fork-exposed `vars.*`.** Only non-sensitive identifiers (`AGENT_APP_ID`, `RELEASE_GATE_APP_ID`, `FIREBASE_APP_ID_ANDROID`, `FACEBOOK_APP_ID`, `FACEBOOK_CLIENT_TOKEN`, `ROUTER_MODEL`) move to GitHub Actions Variables. `ROUTER_BASE_URL` must always pass policy `allow_hosts` validation.
- **CI vs. local config split**: local tools read gitignored `.agents/instance.local.json` (worktrees read the main checkout's file); CI workflows read GitHub Actions Variables (`vars.*`) and never fall back to upstream defaults. Scheduled workflows skip cleanly (`exit 0`) when unconfigured so enabling Actions on a fork never triggers failure storms or probes upstream URLs.

Terraform configures the Google and Facebook sign-in providers. `google_identity_platform_default_supported_idp_config` requires `client_secret` and does not mark it sensitive, so the gcp state holds both client secrets. This is the only exception to the no-secrets-in-state rule (2026-11-27). The secrets reach Terraform only as `TF_VAR_identity_provider_secrets` (a `sensitive` variable, redacted in plans) from `.env`; never on the command line, in tfvars or in logs. A leak of gcp state rotates the `gcp-terraform-state` group. A provider without credentials is not managed; once managed, `apply.sh` refuses to plan without its credentials. Creating the Google OAuth web client and the Meta app has no API and stays in `scripts/human/google` and `scripts/human/meta`.

### 6. Agent-prepares / human-executes setup (`setupctl.py`, `setup-system`, `make setup`)

A single idempotent engine (`scripts/setup/setupctl.py` with `probe`, `plan`, `apply`, and `verify`) powers both the agent skill (`.agents/skills/setup-system/SKILL.md`) and the human terminal CLI (`make setup`) across three profiles: `local-dev`, `fork-agents`, and `full-cloud`.

- If a non-owner selects a profile requiring GitHub/CI control, setup forks safely (`gh repo fork --clone=false --remote=true --default-branch-only=false` + `gh repo set-default <owner>/<repo>`), passes `--repo` explicitly everywhere, and enables Actions only after vars and secrets are ready.
- Agents execute read-only probes, collect multiple-choice human decisions, and prepare non-secret files (`local-dev` stubs, `tfvars`, `import` blocks). Humans execute irreversible cloud/secret writes in their own terminal (`make infra-apply` with a saved `-out=tfplan`, and `make secrets-sync`), preserving ADR 0003.

[`scripts/setup/health.toml`](../../../scripts/setup/health.toml) lists every condition of a ready instance per profile. [`scripts/setup/health.py`](../../../scripts/setup/health.py) evaluates it. `make setup-verify` and the final `make setup` step print the same report. A new manual check is a new `[[check]]` entry. Domain CLIs stay usable on their own; health calls their `--check` modes.

### 7. Direct multi-harness quota-aware selection (ported from T3 Code)

CI and local automated workflows invoke vendor harnesses directly (`claude`, `codex`, `agy`) without a third-party gateway proxy. Harness selection ports the MIT-licensed subscription usage-limit probing and exhaustion logic from `pingdotgg/t3code` into `scripts/agents/harness_usage.py`:

- **Claude (`claude`)**: queries `get_usage` via stream-json control protocol for `five_hour` (session) and `seven_day` (weekly) utilization and reset timestamps.
- **Codex (`codex`)**: queries `codex app-server` JSON-RPC `account/rateLimits/read` for `primary` and `secondary` windows.
- **Antigravity (`agy`)**: queries `v1internal:retrieveUserQuotaSummary` (fallback `fetchAvailableModels`) using `~/.gemini/antigravity-cli/antigravity-oauth-token` (or uses API-key mode with `GEMINI_API_KEY`). If Google rejects the saved login, `agy models` refreshes it through the native CLI. A login that still fails needs owner sign-in.
- **Routing rule**: skip any harness with an exhausted active window (`used_percent >= threshold` and `resets_at > now`), then select the policy-safe installed harness with the highest remaining headroom (`min(100 - used_percent)` across blocking windows), then rank API-key and unknown-quota harnesses in that order. Cache normalized probe results for one minute. Use task routing to choose the model for the selected harness.

### 8. Integration switches and CI tiers

- **`AUTO_MERGE` owns integration** (#921, 2026-12-19): with it on, the gate rebases and merges eligible non-draft PRs; with it unset, empty or `false` it merges nothing and reports each ready PR as `paused`. While the ADR 0012 switch (`RISK_BYPASS`) is active, an unset `AUTO_MERGE` defaults on; an explicit `AUTO_MERGE=false` always pauses.
- **`AGENT_REVIEW` owns automatic reviews and the attestation requirement**: with it on, `pull_request_target` runs adaptive reviews and the gate requires a head-bound attestation while merging; with it off, no automatic review runs and the gate merges green eligible PRs without an attestation, still enforcing green CI, resolved threads, no requested changes and unlifted owner-merge holds. Trusted `@foodsavr-agent review` comments and `make agent-review` dispatch run in both states.
- Both are live operational toggles, so Terraform rejects them in `actions_variables` and `environment_variables`. The owner switches with `make auto-merge MODE=on|off` and `make agent-review-switch MODE=on|off`.
- No label opts a PR in (#625). Every non-draft `develop` PR runs smoke Validation.
- **CI tiers**: `develop` PRs run relational Dart tests and Playwright smoke. The `daily` push runs the full Dart suite with coverage and desktop and mobile Playwright; `weekly` and `stable` reuse that evidence for the same SHA. Pre-push runs only fast, change-scoped static checks; PR CI is the verification ([ci-workflows.md](../ci-workflows.md)).

## History

- **2026-11-26**: stateless repository (instance overlay, no tracked project ids).
- **2026-11-27**: declared health in `health.toml`; sign-in provider secrets allowed in gcp state.
- **2026-11-28**: `SELF_MANAGED_MERGE` replaced `AGENT_AUTO_REVIEW_ENABLED`; CI tiers and no validation hold on `merge/auto`.
- **2026-12-03**: `AUTO_REVIEW` replaced both prior review switches (#594).
- **2026-12-08**: label-free merge gate; `MERGE_GATE_FREEZE` retired; with `AUTO_REVIEW` off the gate merged nothing (#625).
- **2026-12-19**: `AUTO_REVIEW` split into `AUTO_MERGE` and `AGENT_REVIEW` (#921). The earlier switches and `merge/auto` remain historical only.

## Considered options

- **Single Terraform root with `enable_github` / `enable_gcp` toggles**: rejected because GitHub state is repo-scoped while GCP state is environment-scoped; combining them risks destroying production GCP resources during staging applies and breaks unconditional `import {}` blocks.
- **Unified single GitHub App for authoring, merge gate, and promotion**: rejected because `merge-gate.yml` and promote require `workflows: write` and ruleset bypass, which would let a prompt-injected issue modify CI workflows on an in-repo branch and steal secrets/WIF tokens.
- **Terraform `github_branch` with `prevent_destroy = true`**: rejected because downgrading `RELEASE_TOPOLOGY` permanently deadlocks `terraform plan`, and brand-new empty repositories fail with HTTP 409.
- **Third-party model proxy (`yetone/magpie`) in CI**: rejected for now because it adds a third-party proxy in the secret/prompt path, does not remove underlying CLIs for Claude/Antigravity subscriptions, and breaks zero-infra fork reproducibility if self-hosted.

## Consequences

- Any developer can contribute via `local-dev` with zero cloud accounts or secrets, or run an autonomous personal fork/new repo with minimal secrets and zero dirty git diffs.
- `scripts/setup/monitoring.sh` and `scripts/setup/agent_router.sh` will be retired once `setupctl.py` and Terraform cover their responsibilities.
- Implement workflows automatically steer around exhausted subscriptions when multiple harness credentials are configured, without introducing external proxy infrastructure.
