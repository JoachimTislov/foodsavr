---
name: domain
description: Check that an implementation and the domain intent agree on why the code exists. Use when code and specs may have drifted, before changing domain logic, or when a change's reason is unclear.
metadata:
  audience: agent
  variant-of: eval
  chain: "pr-quality, spec, feedback"
---

# Domain

Code and spec are two independent expressions of one intent. They need not mirror each other, but each piece of domain code should trace to a reason the spec gives, and each spec rule should land somewhere in code.

Apply `eval` with this yardstick and evidence.

**Yardstick**: the domain sections of `specs/` (reading order in `specs/INDEX.md`), the ADRs in `specs/decisions/`, and the shaped artifacts (`schemas/`, `registries/`, `contracts/`).

**Evidence**, per code unit in scope:

- the **reason**: the spec line or ADR it serves, found with `knowledge` (`get_why`, `agentctl trace <path:line>`);
- **orphans**: domain code with no traceable reason, and spec rules with no code (spec-ahead rules are expected; `specs/status.md` says which);
- **contradictions**: code that does what the spec forbids, or names a concept differently.

A contradiction is not fixed here: route it through `decision` to learn which side is current, then to `spec` (spec is stale) or an issue (code is wrong).
