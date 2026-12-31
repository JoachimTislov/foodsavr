# Agent Instructions

The one always-loaded context file for every harness (`CLAUDE.md` and `GEMINI.md` are symlinks to it). Do not add harness-specific instruction files or skills; edit this file and `.agents/skills/` only. Everything task-specific lives in skills, loaded on demand.

Before changing code or documentation, read [specs/INDEX.md](specs/INDEX.md) and follow its sync process.

## User preferences

- Be minimal. Write nothing beyond what the user strictly needs to know.
- Put decisions and verification in commit messages, GitHub issues or PRs, and specs as appropriate.
- Keep comments and console output professional; no emojis.
- Write plain US English.
- Do not stop for a question you can answer: with a strong recommendation and a low-risk, reversible change, make it and report it.
- A question that must be asked blocks only the work that depends on its answer; start or continue everything else before ending the turn.
- Use UTF-8 JSONL for repository-maintained logs, one object per line, with a final newline and no blank lines.
- [`.agents/ledger.jsonl`](.agents/ledger.jsonl) and [`.agents/sessions/index.jsonl`](.agents/sessions/index.jsonl) are a bounded audit buffer of at most 50 records in total (ADR 0015); `.agents/events/` is deleted. Nothing writes to them.

## Sessions

- Agent sessions are ephemeral, stateless before deletion, and the repo is the real-time state (ADR 0015, the named development convention). A session is disposable by design: it holds no durable identity in the repository; encode its intent, decisions and reasoning as it works — the `Agent-Session` trailer, decision-bearing commit messages, PR bodies, issues and specs/decisions ADRs — so that by the time it ends it holds no state of its own and deleting it loses nothing. Answer why-questions from the repository and GitHub as they are now (Repowise, Git, GitHub), never from session-local or drifted snapshots.
- When a session ends, settle it with [settle](.agents/skills/settle/SKILL.md): encode anything of value into commits, PRs, issues or specs, then prune the audit buffer to the cap. `scripts/agents/check_logs.py` fails above 50 records.
- Every agent commit carries an `Agent-Session: <harness>:<id>` trailer, and every agent-created or agent-edited issue body ends in the same footer, validated with `agentctl check-issue` before `gh issue create` and before any body-changing `gh issue edit` (`Agent-Session: none (human)` marks a human body; the `Issue attribution` workflow labels a footer-less agent-shaped issue `attribution/missing`) (#1194). Install hooks with `./foodsavr setup hooks` (the commit fails, including amend, when an agent session cannot be stamped). A clone without hooks must pass `scripts/agents/agentctl check-push` before push. Set `AGENT_SESSION_ID=<harness>:<id>` if detection is unavailable. CI runs the base branch's `agentctl check-pr`; it enforces the trailer and the PR body structure in [.github/PULL_REQUEST_TEMPLATE.md](.github/PULL_REQUEST_TEMPLATE.md) on agent PRs, whatever the harness. The [pr](.agents/skills/pr/SKILL.md) skill is the one guide for writing PR bodies. The body carries only `Model-Used`: the commits' `Agent-Session` trailer already identifies the session and harness, so the body must not repeat `Agent-Session`, `Harness` or an author field.
- Use [knowledge](.agents/skills/knowledge/SKILL.md) for code rationale, delivery history and resuming earlier work.
- Check health with `./foodsavr agents status` (or `scripts/agents/agentctl status`). Use `--offline` in CI. Inspect combined harness + API/CI token and cost usage with `./foodsavr agents usage --overview [--format table|json|markdown]`.

## Skills

- Catalog: [.agents/skills/README.md](.agents/skills/README.md), split into agent skills (model-invoked) and human skills (user-invoked; start with `/skills-guide`).
- One standard: author skills only under `.agents/skills/` and agent instructions only in `AGENTS.md`. Never add or edit skills under `.claude/`, `.grok/`, `.vibe/`, `.gemini/`, or `.cursor/`.
- `.claude/skills/`, `.grok/skills/`, `.vibe/skills/`, `.gemini/skills/`, and `.gemini/commands/` are generated projections: edit the source, then run `scripts/agents/agentctl skills sync`; CI runs `skills check` and rejects harness-local copies.
- Dart/Flutter work loads `flutter-standards`. Tracker and label configuration: [.agents/tracker.md](.agents/tracker.md).

## Workflow

- Task order: (1) existing PRs, (2) open issues, (3) new issues (open work lives on GitHub issues, ADR 0001). Run `./foodsavr todo` for the ranked list; its bucket order is repo-decided (`TODO_HIERARCHY` repo variable/env/flag, see `./foodsavr todo --help`).
- Orchestration defaults to the cheapest capable model (`orchestration` work route, `antigravity/gemini-helium` at `tier: "fast"`, `reasoning_effort: "low"` in [.agents/runners/router.json](.agents/runners/router.json) and [.agents/runners/providers.json](.agents/runners/providers.json)); delegate code, review, architecture, and security tasks to specialist/deep routes.
- The main working folder is for meta tasks (agents, docs, research); source-code changes go in a worktree (`./foodsavr work worktree <issue>`), which fetches `origin`, starts a new branch at `origin/develop`, and returns in seconds; the slow bootstrap (pub get, build_runner, Repowise) runs async in the background (log at `.worktree-bootstrap.log` in the worktree) and can be rerun ad-hoc with `bash scripts/bootstrap_worktree.sh <worktree-dir>`.
- Local shell: run commands with absolute paths, give non-interactive commands `< /dev/null`, bound long `git commit`/`git push` and test suites with `timeout`, and use `git switch` / `git switch -c` for branches.
- `./foodsavr check` (analyze, format, test, locale-check) is green before every commit. After two consecutive failures, stop retrying blindly and diagnose. Continue when the cause points to a low-risk, reversible fix; otherwise ask (headless: record the blocker), blocking only the dependent work.
- Commit and push after each completed task or tight batch.
- A change users can notice adds a changelog fragment `assets/changelog/fragments/<PR number>.en.md` and `.nb.md` (bullet lines) instead of editing `assets/changelog/en.md` and `nb.md`; a post-merge step on `develop` (`scripts/github/post_merge.py`, merge-gate.yml) compiles the day's fragments into both files, so parallel PRs never conflict on them (#1166).
- Never bump `version:` in `pubspec.yaml` in a feature PR: the same post-merge step on `develop` applies one patch bump per merged change at merge time (#1167); `scripts/ci/check_no_version_bump.py` fails a PR that edits it.
- Never merge to update a branch: no `git merge` of base into a feature branch, no merge commits. Always `git rebase` onto the base and push with `--force-with-lease`.

## Specs and sync

- `specs/` records current project state and constrains drift (#212, ADR 0001). It is not a higher authority than the rest of the repo. Disagreement with code or other docs is a sync finding: if the code is correct, update the spec. Future intent lives on GitHub issues.
- Shaped artifacts (`schemas/`, `registries/`, `contracts/`) are authoritative where they exist; Markdown points at them, never duplicates them (ADR 0004).
- Before doing repo work, consult `specs/status.md` for domain sync state.
- Sync sessions: docs-only writes, no new concepts, contract-first authority (if the code is correct, the spec is updated). Full rules in #213; shape drift is caught in CI by `scripts/ci/check_shape_sync.dart`.
- New specs/sections/shapes require explicit owner intent, agreed before edits (ADR 0002).
- Autonomous execution boundary per ADR 0003 (`specs/decisions/0003-autonomous-execution-boundary.md`).


## Integration (ADR 0006)

- Install the pre-push hook once per clone with `./foodsavr setup hooks`; it runs `scripts/ci/local_ci.py` for the changed areas. Fix its failures before pushing; never bypass it with `--no-verify`.
- No label opts a PR in (#625). Declare the merge path when you open the PR: `**Door:**` (`two-way` or `one-way`) and `**Blast Radius:**` (`low`, `medium` or `high`) in the body, plus the files it touches. When it is finalized (acceptance met, review addressed), mark it ready for review: every non-draft PR runs Validation, and with `AUTO_MERGE` on it becomes a gate candidate. The gate updates or merges only eligible PRs and reports blockers, such as unresolved threads; readiness alone does not guarantee an update or merge. Convert it to draft before resuming work, then fetch: the gate may have rebased the branch.
- A PR matching an owner-merge rule ([.agents/reviews/owner-merge.json](.agents/reviews/owner-merge.json): one-way door, high blast radius, `risk/security`, security paths, the `security-secrets` or `schema-data-model` signatures, human review tier) is `owner merge`: the gate keeps it rebased and validated and names its remaining blocker, and the owner merges it directly. While the ADR 0012 switch (`RISK_BYPASS=<severity>;<until-date>`) is active, the owner-merge holds at or below that severity do not hold unless a kept hold applies (`specs/decisions/0012-pre-production-risk-bypass.md#gate`); `all` accepts everything, including kept holds. With `AUTO_MERGE` off the gate merges nothing; with `AGENT_REVIEW` off it merges without an agent-review attestation.
- Each open PR has one owner session. Only the owner pushes, labels, rebases or merges it; any other session sends the owner its findings instead.

## Dependabot PRs

For Dependabot PR updates, read the
[PR merge skill](.agents/skills/pr-merge/SKILL.md#dependabot-pr-updates).

## Secrets

- Create, rotate or set secrets (GitHub Actions secrets, `.env` keys) only through `scripts/secrets/rotate.py NAME [NAME ...]`; never call `gh secret set` or edit secret values in `.env` directly.
- Register every new secret in `scripts/secrets/registry.toml` (generator, effort, groups, public, sinks, hint) in the same change that introduces it. Never put values in the registry, code, logs, or commits.
- Any leak means rotation, without waiting for approval: rotate the leaked secret's whole group (`--group NAME` or `@NAME`), since secrets stored together leak together. Give every new secret the groups of the places it is stored.
- `effort` (low | high) describes how complex or time-consuming renewal is, never leak severity. Outside a leak, rotate only what the task needs; `--low-effort` handles routine bulk rotation. Use `--dry-run` to preview.
- Steps that need the owner (browser consent, console clicks, downloaded keys) live in [scripts/human/](scripts/human/README.md), split by domain, intent, and area. Never run them; name the script the owner should run.
- Values shipped in clients by design (bundled `.env`, Firebase client config, Facebook app ID/client token) are not leaked by being visible there; mark them `public = true`.
