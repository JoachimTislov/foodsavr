# ADR 0001: Specs record project state and constrain drift

## Status

Accepted (#212, #213). Owner intent 2026-12-24 (#1083): `specs/` is parity against the project and constrains deviation. It is not a higher authority than the rest of the repo. The FoodSavr repo is one entity. Future intent lives on GitHub issues. Keep `specs/*`.

## Context

Project knowledge is scattered across README.md, INDEX.md, TODO.md, AGENTS.md, `doc/`, issues, and code, with drift between them (#190 findings). Agents and humans need one place that records what the repo currently is, so they can notice and close drift.

## Decision

- `specs/` records the current project state and constrains drift. It does not outrank code, issues, or other docs.
- Future intent lives on GitHub issues, not as a second product roadmap inside `specs/`.
- A standing sync loop (#213) absorbs code and docs state into `specs/`: verifiable stop condition, contract-first (if the code is correct, the spec is updated), docs-only writes, no new concepts, and a replay ledger in `status.md` that forwards to git history rather than duplicating it.

## Consequences

- Where `specs/` and the rest of the repo disagree, treat it as drift: if the code is correct, update the spec. Do not treat `specs/` as winning over the rest of the repo.
- Spec-ahead statements are marked as such and are not "fixed" by sync sessions.
- New design work is issues, not sync PRs.
