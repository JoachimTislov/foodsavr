# For humans

Run `make setup`. The local-dev profile uses [uv](https://docs.astral.sh/uv/getting-started/installation/) to install the pinned Repowise in the checkout. It builds a local index without model calls and disables Repowise telemetry. Run `make setup-verify` to check the pin, the saved telemetry setting, the local index and the MCP connection.

Start your MCP client from the repository root and approve its project configuration if prompted. Repowise refreshes the index when a new MCP server starts. Run `make knowledge` to refresh it on demand, or `make knowledge-setup` to repair the installation. Restart the MCP session to pick up changes during a long-running session. With `make hooks` installed, `git worktree add` (including T3 worktrees) runs a soft Repowise ensure via `.githooks/post-checkout` so agent checkouts get the CLI and index without a manual one-off; set `FOODSAVR_SKIP_REPOWISE=1` to skip.

CI runners skip Repowise installation and indexing. Existing CI checks and unattended workflows can run without its index. If a CI workflow starts using Repowise, add it to that workflow's setup explicitly.

## Local web

`make dev-chrome` runs the web app in Chrome against the local emulators. Prerequisites are the CI-pinned Flutter SDK, the Firebase CLI, and Chrome. The empty-emulator first run and occupied ports are in [local-web.md](local-web.md).

## Approvals and intent

- [ADR 0003](../specs/decisions/0003-autonomous-execution-boundary.md): agents stop and ask before deployments, publishing, production configuration, migrations, secrets, rulesets, protected-branch writes, paid jobs, and customer-visible notifications.
- A PR marked **Door: one-way** needs your approving review.
- New specs, sections, or concepts need your stated intent first ([ADR 0002](../specs/decisions/0002-intent-gated-specs-optimized-verification.md)).

## Steer

- Open an issue with the goal. The `triage/ready-for-agent` label hands it to an agent.
- State intent and constraints in the issue or PR; agents do not infer new scope.
- Mark a finished PR ready for review to let the merge gate integrate it; convert it to draft before you resume work on the branch, then fetch. The gate reports PRs matching an owner-merge rule as `owner merge`: merge those yourself (`make pr-merge PR=<n> OVERRIDE_REVIEW=1 REASON="..."`, dry run unless `APPLY=1`). To pause all gate merges, set `AUTO_MERGE` to `false` (`make auto-merge MODE=off`).
- Contributors outside the repository: see [CONTRIBUTING.md](../CONTRIBUTING.md).

## Actions event policy

GitHub blocks `pull_request_target` in public repositories from 2026-12-02 unless the repository has an Actions event policy. Owner action: run `make setup-event-policy` (or Settings -> Actions -> Policies). It allows `pull_request_target` for exactly `agent-ops.yml`, `merge-gate.yml` and `ops-maintenance.yml`; `make setup-verify PROFILE=fork-agents` checks it.

## Remote Config kill switches

Interactive modules are Firebase Remote Config booleans named `module_<id>`. Flip a key in the Firebase Console to hide that surface without a release. After a catalog change, run `make generate-remote-config`, then `make publish-remote-config ENV=test` (dry run) and `APPLY=1` to add missing keys. Existing live values stay, so a console kill switch is not reset.

## Live state

Docs drift; look at the system instead.

- `make agent-status` shows the agent system's health; `make agent-usage` shows harness quota headroom.
- `make setup LIST=1` shows what is still missing from your setup.
- GitHub pull requests and Actions show work in flight and CI results.
- [Implementation status](../specs/status.md) shows what is built versus planned.
