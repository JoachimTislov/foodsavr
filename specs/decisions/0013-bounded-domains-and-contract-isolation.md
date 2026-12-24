# ADR 0013: Bounded domains and contract isolation

## Status

Accepted (explicit owner intent on Epic #766, which satisfies ADR 0002 for this ADR and for `specs/registries/domains.yaml`; the owner also approved starting Phase 1 with #767 and added two principles, recorded below as "Naming" and "Durability"). Supersedes #503 (hybrid feature-first layout), reconciles #713 (independently configurable domains), and amends [ADR 0005](0005-hybrid-event-log-and-crud.md) and [ADR 0008](0008-feature-modules-entitlements-and-plans.md).

The plain-English parity spec is [domains.md](../domains.md); the mechanical registry is [registries/domains.yaml](../registries/domains.yaml), shaped by [schemas/domains-registry.schema.json](../schemas/domains-registry.schema.json).

## Context

Agents cannot work on the app in parallel safely (#766):

- Coupling concentrates in a few files. `lib/models/product_model.dart` has 67 inbound imports from `lib/`, and `lib/views/collection_detail_view.dart` mixes inventory and shopping-list code.
- An 18-file circular import group is anchored on `lib/utils/product_add_helper.dart` and `lib/widgets/dashboard/dashboard_entry_points.dart`.
- `owners/{uid}/rawEvents` has several writers and mixes external receipts with internal commands.
- Names carry temporary wording: the `foodsavr_` prefix, and vertical terms such as `household` that a change of product direction would force into a rename of code and data.

Two earlier issues approach the same problem. #503 proposes a feature-first layout with one module per product feature; #713 asks for independently configurable domains.

## Decision

### Seven business domains and four non-domain layers

Only business domains live in `lib/domains/<domain>/` and carry a `domain/*` label. The seven domains are `intake`, `catalog`, `inventory`, `shopping_lists`, `history`, `suggestions`, and `insights`. Their responsibilities, the data each owns, and what each does not own are defined in [domains.md](../domains.md).

Four layers are not domains and carry no `domain/*` label:

- `lib/contracts/`: pure-Dart IDs, value snapshots, commands, outcomes, events, route intents, and the `ExportContributor` and `ErasureHandler` interfaces.
- `lib/platform/`: authentication, the owner and group resolver, `FeatureModuleScope`, the `DomainEventBus`, the local key-value store, startup and offline-sync tasks, and the export and erasure runner.
- `lib/ui/`: the design system, with no import of `lib/domains/`, `lib/platform/`, or `lib/app/`.
- `lib/app/`: the composition shell, which reaches a domain only through its `api.dart` and `routes.dart`.

The pure-Dart package `packages/core/` holds the intake, matching, and shelf-life algorithms.

The allowed imports of each domain and layer form an acyclic graph. A domain imports the `api.dart` of the domains it depends on and never the `src/` of another domain:

| Domain | May import |
|---|---|
| `catalog`, `history` | No other domain |
| `inventory` | `catalog` |
| `shopping_lists` | `catalog`, `inventory` |
| `intake` | `catalog`, `inventory`, `shopping_lists` |
| `suggestions` | `catalog`, `inventory`, `history` |
| `insights` | `inventory`, `history` |

All domains may import `lib/contracts/`, `lib/ui/`, and `lib/platform/`, and none may import `lib/app/`. `scripts/ci/check_domain_imports.dart` enforces the graph (Phase 1, S2).

### Naming

- Rename `packages/foodsavr_core/` to `packages/core/` in S0, and use no `foodsavr_` prefix in new code.
- Use no vertical or product term (`household`, `family`, `pantry`) in code, schemas, or contracts. Use `owner`/`ownerId`, `group`, `inventory`, `catalog`, `intake`, and `history` instead, so the product wording can change without a rename of code or data. Domain id, folder, personal types, and the owner-scoped collection path use US `catalog` / `Catalog*` after #866 (legacy British `catalogue` is migrated by an idempotent client path rewrite).
- Avoid redundant qualifiers. Write `events` in a new name; `rawEvents` is named only where the legacy Firestore collection already exists.
- The vocabulary table is in [domains.md](../domains.md#neutral-vocabulary).

### Durability

- **Runtime durability.** Persisted runtime state and real history carry a migration burden. Preserve them faithfully, as git preserves history: never sanitize them and never discard them lightly.
- **Conventional agility.** Everything outside persisted runtime state (folders, layout, labels, prose, code without persisted state) is convention. It must not slow down development or add ceremony with little value.
- Every addition, layer, or rename must remove coupling, enforce an isolation boundary, or unblock a planned slice. Existing mechanisms that already scale stay as they are: one locale file per language, `assets/changelog/{en,nb}.md`, one `firestore.rules`, `injectable` auto-discovery, and idiomatic Flutter inside `lib/domains/`.

### Contracts and folders (`D1`, `D2`)

- Contracts start in `lib/contracts/`, pure Dart, with no Flutter or database import. They move to `packages/contracts/` only when a second runtime needs them.
- All seven domains are declared in `registries/domains.yaml` and in `.agents/github/labels.json`. A `lib/domains/<domain>/` folder is created when its first real slice lands, never as an empty shell.
- A domain folder holds `api.dart` and `src/`. It adds `routes.dart` only if it owns screens and `testing.dart` only when another domain needs a shared fake. A domain has no per-domain `DOMAIN.md`.
- Keep `injectable` auto-discovery (`@LazySingleton(as: ...)` into the gitignored `injection.config.dart`). A domain becomes a `packages/<domain>/` package only when a second runtime needs it.

### Commands and events (`D3`, `D11`)

- A command calls the owning domain's `api.dart` directly: `intake` and `shopping_lists` call `inventory`.
- Passive recording goes through an awaitable, fail-soft `DomainEventBus` in `lib/platform/`. `publish(event)` awaits its handlers, so Firestore offline persistence queues the `owners/{ownerId}/history` write before the user action returns. A handler that is paused or fails is caught, so producers are never blocked. The producer of an event never imports `history`.
- `history` queries with a single-field `orderBy('occurredAt')` and filters by `type` in Dart, which needs no composite index.

### Intake, duplicate prevention, and effects (`D5`, `D9`)

- `intake` is stateless by default: review is session-only and no external data is persisted. A future opt-in external log stays inside `intake`.
- Preventing duplicates across rescans is accepted in [ADR 0014](0014-duplicate-registration-prevention.md) (#768) and implemented by `intake` in `lib/domains/intake/src/duplicate_detector.dart`. Cleared-receipt persistence of #739 is recorded on that issue.
- A stock effect keys its idempotency and its revert on an explicit `operationId`.
- ADR 0005 is amended: external raw payloads are no longer written to `rawEvents`.

### Capture control, partial revert, and the paused outbox (`D4`, `D6`, `D8`)

- An admin of the owner or group controls whether purchases are captured in `history`.
- Reverting a partially consumed effect removes the remaining units and reports the shortfall. Stock never goes negative.
- `owners/{ownerId}/pending/{operationId}` is the outbox used while inventory is paused. An entry is create-only and applies once when inventory resumes; it is canceled if it is unchecked before resume.

### Erasure and portability (`D7`, `B1`)

- `firestore.rules` sets `allow update: if false; allow delete: if isPersonalOwner(ownerId);` on `owners/{ownerId}/rawEvents` and `owners/{ownerId}/history`. The rule applies to personal owners only, never to a shared `groupId`.
- The runner in `lib/platform/` erases in chunks of at most 500 operations. It also erases the legacy `rawEvents` and wipes the local key-value store. An emulator test erases more than 500 documents.

### Plumbing (`D10`, `D12` to `D14`, `A1` to `A5`)

- `D10`: one prefix-scoped `LocalKeyValueStore`.
- `D12`: domain preferences move out of `PreferencesController`.
- `D13`: `StartupTask` and `OfflineSyncTask` become plugins with several bindings.
- `D14`: #712 ships a small idempotent client migration, so existing development and alpha accounts keep their data.
- `A1`: keep one `assets/translations/<locale>.json` per language and sort only the existing top-level keys. New domain keys go under `<domain>.*`, checked by `scripts/locale/check_localizations.dart`. Keep `assets/changelog/{en,nb}.md` as it is.
- `A2`: drop `go_router_builder` and `routes.g.dart` in S2. `lib/app/router.dart` builds a plain dynamic `GoRouter` from each domain's `List<RouteBase>`, and typed `RouteIntent` contracts replace the six `PageTrail.push` calls.
- `A3`: keep one `firestore.rules`, with one owning slice per batch, and fix the stale notes in `.agents/skills/queue-planner/references/hot-files.md` and ADR 0005.
- `A4`: #503 is superseded by this ADR.
- `A5`: `.agents/github/labels.json` manages the `domain/` prefix for the seven business domains only. The labels are multi-valued on pull requests through `domain_rules`, preserved on issues, and provisioned by Terraform.

Other seams that stay open for other countries: the UI language (`Locale`) is separate from the `Market`/`Country`, and loyalty adapters, receipt and expiry parsers, and barcode lookup providers are pluggable registries.

### Rollout

The domains are built in slices, and each slice merges before the next starts:

1. **S0 (#767)**: this ADR, `specs/domains.md`, the registry and its schema, `lib/contracts/`, the `packages/core` rename, and the `domain/*` labels.
2. **P0.5 (#769)**: break the circular import group.
3. **S2 (#770)**: `check_domain_imports.dart`, the router rewrite, and CI fixes.
4. **S3 (#771)**: the first vertical slice, `intake` to `inventory`, with `owners/{ownerId}/effects` behind `InventoryApi`.
5. **#768**: the design for preventing duplicates across rescans, accepted as [ADR 0014](0014-duplicate-registration-prevention.md) and implemented in `intake`.
6. **Phase 2**: the remaining plumbing and the other domains, until every domain lives under `lib/domains/`.

## Consequences

- Agents can build, change, and test separate domains in parallel, with no shared `src/` imports and a small blast radius.
- A persistence backend can be replaced inside one domain's `src/` adapter without a change to contracts or to callers in other domains.
- #503 is superseded: modules and domains relate many-to-many (ADR 0008 amendment), instead of one feature module per folder.
- #713 is answered: each domain is an isolated boundary with declared dependencies. Domain lifecycle modes and pausing arrive in Phase 2 (S7).
- `lib/contracts/` is pure Dart, so it compiles and tests without Flutter or Firebase.
- Existing code moves gradually; until Phase 2 is complete, `lib/services/`, `lib/views/`, and `lib/models/` coexist with `lib/domains/`.
