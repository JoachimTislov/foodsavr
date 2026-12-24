# FoodSavr Source of Truth

This folder records the current FoodSavr project state and constrains drift (#212, ADR 0001). It is not a higher authority than the rest of the repo. The sync loop (#213) keeps it aligned with the code. Future intent lives on GitHub issues. Agents: read [status.md](status.md) first, claim a domain, and follow the loop rules in #213.

## Reading order

1. [architecture.md](architecture.md) — system context and boundaries
2. [domains.md](domains.md) — the seven business domains and four non-domain layers, their command and event flows, and the neutral vocabulary (ADR 0013)
3. [user-stories.md](user-stories.md) — user-intent spec: stories, kickstarters, imports/exports, platform behavior
4. [data-model.md](data-model.md) — LineItem and persistence
5. [ingestion-pipeline.md](ingestion-pipeline.md) — normalization to confidence gate
6. [integrations.md](integrations.md) — per-source ingestion contracts
7. [ios-widgetkit-bridge.md](ios-widgetkit-bridge.md) — iOS WidgetKit loyalty-card bridge contract
8. [mcp-server.md](mcp-server.md) — remote MCP tools and shared package
9. [qa-testing.md](qa-testing.md) and [ci-workflows.md](ci-workflows.md) — quality gates
10. [deployment-levels.md](deployment-levels.md) — levels ladder, environments, triggers, bootstrap
11. [agent-system.md](agent-system.md) — using and managing the agent system, workflows, and PR integration
12. [status.md](status.md) — built vs spec'd vs unbuilt, and the spec sync ledger
13. [decisions/](decisions/) — ADRs

Shaped artifacts (authoritative where they exist, per ADR 0004): [schemas/](schemas/) and [registries/](registries/services.yaml) — mechanically validated against code (registry anchors; schema properties vs anchored model fields, in both directions) by `scripts/ci/check_shape_sync.dart` in CI. That includes the feature registry shape [schemas/feature-registry.schema.json](schemas/feature-registry.schema.json) and the bundled catalog [registries/feature-modules.yaml](registries/feature-modules.yaml), the catalog-derived Remote Config templates in `deploy/remote-config/`, and the domain registry [registries/domains.yaml](registries/domains.yaml) with its shape [schemas/domains-registry.schema.json](schemas/domains-registry.schema.json) (no code anchor: its dependency graph must be acyclic and its labels must match `.agents/github/labels.json`). [contracts/](contracts/mcp-tools.yaml) (MCP tools; raw/domain event schemas per ADR 0005; entitlement and legal-document schemas per ADR 0008 and ADR 0009) are spec-ahead and not validated by that checker.

## Authoritative vs derived

- Files in this folder record what the system is today and constrain drift. Shaped artifacts (`schemas/`, `registries/`, `contracts/`) are authoritative where they exist (ADR 0004).
- `README.md`, `INDEX.md` (root), `TODO.md`, and `doc/` are historical/entrypoint material. Disagreement with this folder is drift: if the code is correct, update the spec (ADR 0001).

## Update rules

See #213 (abstract sync loop). In short: contract-first — if the code is correct, the spec is updated; sync sessions write docs only and add no new concepts.
