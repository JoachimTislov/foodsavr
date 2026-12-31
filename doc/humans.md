# For humans

Run `./foodsavr` in a terminal for the interactive menu, or `./foodsavr setup`. The local-dev profile uses [uv](https://docs.astral.sh/uv/getting-started/installation/) to install the pinned Repowise in the checkout. It builds a local index without model calls and disables Repowise telemetry. Run `./foodsavr setup verify` to check the pin, the saved telemetry setting, the local index and the MCP connection.

Start your MCP client from the repository root and approve its project configuration if prompted. Repowise refreshes the index when a new MCP server starts. Run `./foodsavr setup knowledge` to refresh it on demand, or `./foodsavr setup knowledge setup` to repair the installation. Restart the MCP session to pick up changes during a long-running session. With `./foodsavr setup hooks` installed, `git worktree add` (including T3 worktrees) runs a soft Repowise ensure via `.githooks/post-checkout` so agent checkouts get the CLI and index without a manual one-off; set `FOODSAVR_SKIP_REPOWISE=1` to skip.

CI runners skip Repowise installation and indexing. Existing CI checks and unattended workflows can run without its index. If a CI workflow starts using Repowise, add it to that workflow's setup explicitly.

## Local web

`./foodsavr run chrome` runs the web app in Chrome against the local emulators. Prerequisites are the CI-pinned Flutter SDK, the Firebase CLI, and Chrome. The empty-emulator first run and occupied ports are in [local-web.md](local-web.md).

## Approvals and intent

- [ADR 0003](../specs/decisions/0003-autonomous-execution-boundary.md): agents stop and ask before deployments, publishing, production configuration, migrations, secrets, rulesets, protected-branch writes, paid jobs, and customer-visible notifications.
- A PR marked **Door: one-way** needs your approving review.
- New specs, sections, or concepts need your stated intent first ([ADR 0002](../specs/decisions/0002-intent-gated-specs-optimized-verification.md)).

## Steer

- Open an issue with the goal. The `triage/ready-for-agent` label hands it to an agent.
- State intent and constraints in the issue or PR; agents do not infer new scope.
- Mark a finished PR ready for review to let the merge gate integrate it; convert it to draft before you resume work on the branch, then fetch. The gate reports PRs matching an owner-merge rule as `owner merge`: merge those yourself (`./foodsavr pr merge --pr <n> --override-review --reason "..."`, dry run unless `--apply`). To pause all gate merges, set `AUTO_MERGE` to `false` (`./foodsavr pr auto-merge off`).
- Contributors outside the repository: see [CONTRIBUTING.md](../CONTRIBUTING.md).

## Actions event policy

GitHub blocks `pull_request_target` in public repositories from 2026-12-02 unless the repository has an Actions event policy. Owner action: run `./foodsavr setup event-policy --apply` (or Settings -> Actions -> Policies). It allows `pull_request_target` for exactly `agent-ops.yml`, `merge-gate.yml` and `ops-maintenance.yml`; `./foodsavr setup verify --profile fork-agents` checks it.

## Remote Config kill switches

Interactive modules are Firebase Remote Config booleans named `module_<id>`. Flip a key in the Firebase Console to hide that surface without a release. After a catalog change, run `./foodsavr deploy remote-config generate`, then `./foodsavr deploy remote-config publish --env test` (dry run) and `--apply` to add missing keys. Existing live values stay, so a console kill switch is not reset.

## Schema migrations

Firestore is schemaless on write and schema-dependent on read, so document changes ship as one of three strategies, chosen per change. You run the batch strategy yourself with `scripts/update_schema.dart`; the other two live in app code.

1. **Lazy (client-side) migration** is the default for incremental field changes: transform documents on read when `schemaVersion` is older than the current app version, and optionally write the upgraded shape back on save. Zero downtime, but reader compatibility logic stays until old app versions retire.
2. **In-place batch migration** rewrites matching documents server-side. Keep a single batch within Firestore's 500-write commit limit, and split larger cleanups into several migration files. Use it only for changes that must apply uniformly, including to inactive accounts.
3. **Expand and contract** handles breaking renames: add the new field and write both, backfill existing documents, then switch clients to read and write only the new field and drop the legacy one once old versions retire.

Every evolving document carries an integer `schemaVersion` so parsers know which shape they are reading, and model deserializers give missing fields safe defaults so newer clients read older documents without null errors.

Run batch migrations with `scripts/update_schema.dart`. Against the local emulator it writes directly (the emulator must be running). Against a remote database it is dry-run by default and asks before applying; set `DRY_RUN=true` to force a dry run non-interactively and `FORCE=true` to skip the prompts and apply. Remote runs need `FIRESTORE_REMOTE=true`, `FIREBASE_PROJECT_ID`, and `FIREBASE_TOKEN` (from `gcloud auth print-access-token`). The script applies the JSON migration definitions in `migrations/`, refuses to remove the protected fields listed in `migrations/permanent.json` (`id`, `userId`, `createdAt`, `updatedAt`, `email`, `schemaVersion`), and records each applied migration in the `_migrations` collection so it never runs twice.

## Live state

Docs drift; look at the system instead.

- `./foodsavr agents status` shows the agent system's health; `./foodsavr agents usage` shows harness quota headroom.
- `./foodsavr setup --list` shows what is still missing from your setup; `./foodsavr doctor menu` lists every manual bypass.
- GitHub pull requests and Actions show work in flight and CI results.
- [Implementation status](../specs/status.md) shows what is built versus planned.
