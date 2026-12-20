# Agent session traceability

Commit trailers identify the sessions that produced agent changes. Install `make hooks` for automatic detection, or set `AGENT_SESSION_ID=<harness>:<id>`. Use `agentctl sessions current` for the detected identity and reopen hints, and `agentctl sessions commits <id>` for matching trailers. GitHub links commits to PRs, closing issues, checks and workflow runs.

## Traceability (#271)

`agentctl check-pr` requires a git trailer `Agent-Session: <harness>:<id>` on each non-bot commit (parsed with `git interpret-trailers --parse`; a line in the message body does not count) and an agent PR body that follows the PR template: non-empty `Model-Used` (exact model ID) plus the template's `Summary`, `Evidence` and `Merge danger` sections, whatever the harness. The body repeats nothing the commits already carry — no `Agent-Session`, `Harness` or author field; only a human-only PR declares `Agent-Session: none (human)`. CI runs that checker from the base branch's tree. A human-only PR can declare `Agent-Session: none (human)` in its body. `make hooks` stamps the trailer at commit time and fails the commit when an agent session cannot be stamped; `agentctl check-push` rejects the tip before push when hooks were not installed. `agentctl sessions current` records the detected model in `.agents/state/sessions.jsonl` (not the frozen index). PR commits expose session identity through their `Agent-Session` trailers; issue bodies may include the session footer where needed.

The legacy ledger, index and per-event files are frozen under #665. `agentctl sessions list` and `sessions find` read the historical index. The deprecated `agentctl trace` and `context` also consult frozen history and Git. Pass `--online` to enrich explicit references with GitHub.

## Transcript archive (#278)

Use native harness history to reopen recent sessions. `agentctl sessions fetch <session-id>` reads a frozen archive pointer or searches the configured bucket by ID. Explicit archival can still upload a redacted bundle and print its URI. Historical backfill uses the frozen index as its candidate list. The archive lives outside Git and session completion no longer triggers it.
