---
name: prune
description: Remove stale operational dependencies: dead feature flags and kill switches, expired temporary bypasses, legacy config or secret shims, finished tuning knobs, ratchet baselines, and orphaned operational refs or workflows. Use when the user asks to prune stale flags, kill switches, temporary shims, or operational dependencies, or runs /prune.
metadata:
  audience: agent
---

# Prune

Remove operational scaffolding that no longer has a job: controls, shims, experiments, and migration wiring that still sit in the live path after their rollout, incident, migration, or experiment ended. This is the operational counterpart to [cleanse](../cleanse/SKILL.md): cleanse removes misleading repo text and tests; prune removes live dependencies and their wiring.

## Targets

Scope to the path, control, or subsystem the user named; otherwise survey these classes across the repository:

1. **Feature flags and kill switches** — Remote Config keys `module_<id>` declared in `specs/registries/feature-modules.yaml` (ADR 0008), repository variables such as `FIREBASE_HOSTING_ENABLED`, `AUTO_HEAL_ENABLED`, `AUTO_HEAL_MERGE`, `AUTO_MERGE`, `AGENT_REVIEW`, `TELEMETRY_POLL_ENABLED`, `MONITOR_TARGET_URL`, and other env or feature gates. Stale when the feature or module is retired, the key has no reader, or the replacement is live. A launched module's kill switch is still a live rollback control; keep it while the module exists.
2. **Time-boxed bypasses and overrides** — `RISK_BYPASS=<severity>;<until-date>` (ADR 0012), temporary gate overrides, incident freezes, and migration-only toggles. Stale when the date is past, the guarded phase ended, or the condition no longer exists.
3. **Legacy config and secret shims** — `MERGE_GATE_TOKEN` (replaced by the Release-Gate App), `WEB_ENV_B64` and `ANDROID_ENV_B64` (replaced by `APP_ENV`; see `scripts/secrets/registry.toml` and `specs/ci-workflows.md`), old activation variables, fallback env readers, and legacy data-path fallbacks such as `catalogue` and `rawEvents`. Stale once the replacement is live in every target environment and every reader has moved. Persisted-data compatibility carries a migration burden (ADR 0013); prune it only after live data and rules are verified migrated.
4. **Finished experiments and tuning knobs** — knobs in `.agents/tuning.json` and their repository variables (for example `MERGE_TRAIN_DEPTH`; `scripts/github/tuning.py`, `scripts/agents/agent_audit.py`). Stale once a winner is recorded and pinned, or the experiment is abandoned; remove the knob, consumer branches, audit metrics, and spec reference together.
5. **Ratchet baselines and migration allowlists** — `scripts/ci/di_roots_baseline.txt` and `scripts/ci/domain_imports_baseline.txt` (only shrink), `.agents/github/labels.json` `legacy_label_map`, retired-workflow rules in `.github/check-classes.json`, and temporary allowlists or exemptions. Remove entries that no longer match anything live; check live GitHub state before removing a compatibility map used for older issues, PRs, or runs.
6. **Orphaned operational resources** — active workflows whose file is gone (`scripts/agents/agentctl workflow disable-orphaned`), stale remote refs (`merge-train/pr-*`), obsolete maintenance schedules, unused repository variables or secrets, and stale operational worktrees or branches.

## Workflow

1. **Bound the pass.** Take the user's scope or list the classes above you will survey. State the live surfaces checked. Do not expand into unrelated refactors.
2. **Inventory with evidence.** For every candidate record: name, definition and reader paths, live state (read-only), why it is stale, proposed action, and risk. Read remote state with read-only commands (`gh variable list`, `gh secret list` names only, `gh label list`, workflow inventory); inspect Remote Config through its authorized tool. Unverified live state means keep.
3. **Verify source of truth.** Check code readers and tests, the canonical spec, registry, and schema (`specs/INDEX.md`, `specs/status.md`, ADR 0008, ADR 0012), and live state. Classify each candidate as **stale** (no reader, expired, replacement live, migration condition met), **live** (still gates behavior or rollback; record what would make it stale), or **owner action** (ADR or spec decision, secret deletion, production Remote Config change, Terraform apply). Contract-first: when code is right, sync the spec; do not invent new spec concepts (ADR 0002).
4. **Prune.** Remove the whole dependency in one coherent change: definition, reader or branch, env and workflow wiring, tests and fixtures, registry or schema and spec entries, and stale pointers. Follow ownership rules:
   - Local code, config, and docs: edit directly and keep one home for each fact.
   - GitHub variables, labels, Remote Config, workflows, and refs: change only when the user put them in scope; if Terraform manages them (`infra/terraform/github/`, `infra/terraform/gcp/`), update source and use its apply path instead of drifting live state.
   - Secrets: never print values; create or rotate only through `scripts/secrets/rotate.py`. Deleting a legacy secret is an owner action; name the secret and the owner step.
   - Decision records: leave ADRs as history; an ended temporary ADR or retired concept goes through the `spec` skill with owner intent.
   - Persisted data: keep compatibility shims until migration verification says otherwise (ADR 0013).
5. **Prove it.** Run the narrowest relevant checks for every touched surface: `./foodsavr check` for code, `dart run scripts/ci/check_shape_sync.dart` for registries or schemas, `dart run scripts/ci/check_di_roots.dart` and `dart run scripts/ci/check_domain_imports.dart` for baselines, `python3 -m unittest scripts/github/test_sync_labels.py` for labels, and `scripts/agents/agentctl skills check` for skills. Grep to confirm no reader references remain. For remote removals, re-read live state and confirm workflows and promotion still work. If nothing changed, still run the read-only checks.
6. **Report.** End with a short ledger:
   - Removed: dependency, location, and evidence.
   - Kept (why): live control and its removal trigger.
   - Owner actions: exact remote, decision, or data step.
   - Verification: command + result.

## Hard rules

- Evidence, not age: a default-on flag or old variable is stale only after proving no reader, expiry, replacement, or completed migration.
- Keep active rollouts, live kill switches, and rollback controls.
- One removal at a time: no drive-by renames, formatting, or refactors.
- Do not commit unless the user asks.
