# Provider runners

Provider runners are adapters, not sources of truth. The command and session
ID metadata in `providers.json` was checked against the installed CLI help on
November 17, 2026; adapters must re-probe versions before execution. Each adapter must accept
the normalized workflow plan, expose a provider session ID, emit structured
events, preserve the raw provider result outside Git, and return a normalized
result that satisfies `.agents/workflows/result.schema.json`.

The command hints in `providers.json` are capability metadata. `agentctl doctor`
re-probes the installed command and version, checks the declared headless flags,
and reports whether the provider is policy-safe for the default read-only
policy. `agentctl policy compile --provider <name>` emits the same decision for
CI adapters. Planning and healing never start a provider process.

An available provider is not automatically policy-safe. A provider must have a
verified version and headless command contract, plus declared native enforcement
for every requested filesystem, network, Git, and GitHub permission. Providers
without that enforcement remain visible to routing diagnostics but fail closed
at execution time.

A provider may declare `permission_modes` keyed by filesystem permission. A
mode replaces the headless flags, enforced permissions, and required flags as a
whole, and is selected only when a workflow requests that filesystem
permission. Codex (`--sandbox workspace-write`) and Claude (`--permission-mode
acceptEdits --permission-prompts none`) declare `workspace-write` with Git,
network, and GitHub still read-only or none: the model edits an isolated
worktree, and the runner commits and publishes the exported patch.

CI runners can supply trusted, environment-specific manifests without changing
the repository source layer. Set `AGENT_RUNNERS_FILE`, `AGENT_POLICY_FILE`, and
`AGENT_ROUTER_FILE` to override the provider, policy, and router manifests.
Set `AGENT_KNOWLEDGE_SCHEMA` and `AGENT_KNOWLEDGE_DB` through trusted runner configuration. Workflow results and per-run `events.jsonl` belong under disposable runner state or in Actions artifacts.

Required adapter lifecycle:

1. `probe` — command, version, authentication, and headless capability.
2. `start` — workflow ID, run ID, prompt/context, policy, and worktree.
3. `events` — normalized session ID, tool events, files, provider output, and
   usage counters. `agentctl` persists these as ignored `events.jsonl` run
   artifacts. Provider
   artifacts are normalized by default; raw capture requires explicit
   `--capture-raw` plus a policy allowance, and is redacted and mode-restricted.
4. `result` — acceptance checks, artifacts, references, and final status.
5. `cancel` — bounded cancellation and cleanup.

Usage is best-effort and provider-neutral: recognized token/cost fields are
aggregated into the result's `usage` object. Missing usage
does not fail a run; missing required session IDs still does. Provider-specific
fields are declared in `providers.json` so adapters can add mappings without
changing workflow files.

Policy compilation passes the normalized policy to the adapter. An adapter
must translate only capabilities it can enforce and fail closed for the rest;
it must never silently broaden filesystem, network, Git, or GitHub permissions.
Acceptance commands also enforce `network: allowlisted` against the policy's
`allow_hosts` entries, including subdomains, before they are executed.

This boundary lets Codex, Claude, Cursor, OpenCode, Gemini, Vibe, and Copilot vary in
native CLI syntax without leaking that syntax into workflow definitions.

## Model-to-work decision routing

`router.json` (validated by `router.schema.json`) maps canonical work types and
complexity tiers to policy-safe `(provider, model)` preferences. By default,
`decision_provider.enabled` is `false` and `agentctl` resolves routes locally
using `LocalWorkClassifier` and `work_routes`. When an external OpenAI-compatible
decision endpoint is enabled (`engine: "typed-decision"`), `agentctl` uses the
configured `ROUTER_BASE_URL`, `ROUTER_API_KEY`, and `ROUTER_MODEL` environment
variables (registered in `scripts/secrets/registry.toml`) with strict
`route_decision` JSON Schema output and falls back to the local selector on any
network, policy, or validation error.

Setup, diagnostics, and overrides:

- `scripts/setup/agent_router.sh --check` (or `./foodsavr agents router check`): non-mutating
  audit of `ROUTER_*` environment/`.env` state, active router manifest, policy
  `allow_hosts` alignment, `agentctl doctor`, and local `router decide`.
- `scripts/setup/agent_router.sh --local-only` (or `./foodsavr agents router setup`):
  configures/verifies deterministic local mode and checks `agentctl heal` +
  `./foodsavr agents router matrix` (`scripts/agents/agentctl router matrix`).
- `scripts/setup/agent_router.sh --enable-remote [--override-file <path> | --in-place] [--github] [--allow-host] [--probe]`:
  validates `ROUTER_BASE_URL`, `ROUTER_API_KEY`, and `ROUTER_MODEL`, persists them
  exclusively through `scripts/secrets/rotate.py`, writes an untracked override
  file (default `.agents/state/router.override.json` for `AGENT_ROUTER_FILE`),
  and optionally runs a live strict `route_decision` probe.
- `scripts/agents/agentctl router status` and `scripts/agents/agentctl router configure`:
  inspect readiness/credentials (without printing secret values) and update or
  emit validated router and policy allowlist configurations.

### Cheapest-model orchestration policy

`orchestration` and `triage` are fast-tier, low-effort routes in `router.json`
prioritizing the lowest-cost policy-safe model (`antigravity/gemini-helium`
first, `reasoning_effort: "low"`, with deterministic local tie-breaking by
`cost_rank` and `speed_rank`). Specialist/deep routes (`implementation`,
`refactoring`, `review`, `architecture`, `security`) remain mapped to stronger
code and reasoning models (`gemini-4-hydrogen`, `claude-opus-5-5`,
`gpt-6.2-sol`, etc.).

## Usage, billing metadata, and cost overview

`providers.json` (validated by `providers.schema.json`) supports optional
billing metadata at the provider and model levels:

- `billing_mode`: `"subscription-quota"`, `"metered-api"`, or `"unknown"`.
- Optional unit rates (`input_usd_per_1m`, `output_usd_per_1m`,
  `cached_input_usd_per_1m`) when known; omitted rates are reported as
  `pricing unknown` rather than guessed.

Run `scripts/agents/agentctl usage --overview [--format table|json|markdown] [--since 7d|all]`
(add `--offline` in CI to skip live quota probes) to view a unified breakdown
across:

- **Harness usage:** local `agentctl` runs (`.agents/state/runs/*/result.json`
  and `events.jsonl`), telemetry SQLite/JSONL records, and local T3 Code,
  Claude Code, Codex, and Antigravity session transcripts.
- **API & CI usage:** `github-actions` telemetry records, `ROUTER_*` decision
  logs (`--router-log`), and metered API snapshots (`--api-usage`).
- **Billing & role separation:** keeps `subscription-quota` usage distinct from
  `metered-api` USD spend and splits `orchestrator` vs `worker` token share.
