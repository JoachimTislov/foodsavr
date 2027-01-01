# Domains

This spec is the plain-English parity spec for Epic #766. It defines the seven business domains, the four layers that are not domains, how they talk to each other, and the words you must use in code, schemas, and contracts. The decisions and their reasons are in [ADR 0013](decisions/0013-bounded-domains-and-contract-isolation.md); the mechanical list of domains, collections, and allowed dependencies is [registries/domains.yaml](registries/domains.yaml).

The goal is isolation: several agents and people must be able to build, change, and test separate domains at the same time without merge conflicts, a wide compile or test blast radius, or one domain breaking another at runtime.

## Business domains and non-domain layers

Only business domains live in `lib/domains/<domain>/` and carry a `domain/*` label. Infrastructure, contracts, the design system, and the composition shell are layers, not domains, and never carry a `domain/*` label.

### The seven business domains

Each domain owns its data, and that ownership is exclusive: another domain reaches the data only through the owning domain's `api.dart`.

| Domain | Label | Owns | Does not own |
|---|---|---|---|
| `intake` | `domain/intake` | The external boundary: receipt OCR, barcode scanning, loyalty adapters, the Intake Import view, the grocery source list, and the session-only review of what came in | Stored grocery credentials. Those stay on the device secret store or the integration BFF. A review lives for the session. A future opt-in log of external input stays inside `intake` |
| `catalog` | `domain/catalog` | Two catalogs: the **personal catalog** at `owners/{ownerId}/catalog` (`CatalogApi` / `CatalogEntry`), with a transitional `owners/{ownerId}/catalogue` fallback while deployed rules lag #866, and the **shared catalog** of GTIN-keyed facts for everyone (`SharedCatalogApi` / `SharedCatalogRecord`, provenance required). Also regional lookup providers (e.g. Open Food Facts) and transitional global-registry suggest/review on `CatalogApi` (publication feed into shared; browse/present gated by feature module `sharedCatalog`) | Stock, quantities, or expiry of what you own; prices or promotions |
| `inventory` | `domain/inventory` | Current stock and expiry at `owners/{ownerId}/inventory`, and the idempotency ledger of applied stock effects at `owners/{ownerId}/effects` | History of any kind. `inventory` publishes what happened and keeps no event log |
| `shopping_lists` | `domain/shopping-lists` | Active shopping lists at `owners/{ownerId}/shopping`, the paused-inventory outbox at `owners/{ownerId}/pending`, and the check-off and buying workflow | Stock levels. Buying an item hands stock to `inventory` through a command |
| `history` | `domain/history` | The internal append-only log at `owners/{ownerId}/history` and its device cache: stock added, consumed, discarded, and reverted; list items bought and buy reverted; and opt-in observed purchases | Decisions. `history` records facts; it never changes stock or lists |
| `suggestions` | `domain/suggestions` | Derived, replaceable caches: smart shopping suggestions and shelf life learned from `history` | Source data. A cache is deleted and rebuilt at any time |
| `insights` | `domain/insights` | The activity feed, waste and spend projections. It reads `history` and the current expiring-soon snapshot from `inventory` | Its own long-lived records |

The domain `intake` is named `intake` and not `import`, because `import` is a reserved word in Dart.

The personal Products tab (`/dashboard/products`, #1241) is composition shell, not a domain: it reads the personal catalog through `CatalogApi` and stock summaries through `inventory`, and writes base-product changes only through `CatalogApi` — never expiry, which stays on `inventory` surfaces.

### The four non-domain layers

The layers below serve every domain. They carry no `domain/*` label.

| Layer | Location | Holds | Must not import |
|---|---|---|---|
| Contracts | `lib/contracts/` | Pure-Dart IDs, value snapshots, commands, outcomes, events, route intents, and the `ExportContributor` and `ErasureHandler` interfaces | Flutter, Firebase, Firestore, or any folder under `lib/` |
| Platform | `lib/platform/` | Headless authentication, the owner and group resolver, `FeatureModuleScope`, the `DomainEventBus`, the local key-value store, startup and offline-sync tasks, and the export and erasure runner | `lib/domains/`, `lib/ui/`, `lib/app/` |
| Design system | `lib/ui/` | The UI kit: Material 3 configuration, theme, adaptive layout, and common widgets | `lib/domains/`, `lib/platform/`, `lib/app/` |
| Composition shell | `lib/app/` | `main.dart`, the router, the dashboard, navigation, settings, and the product-add helper | The `src/` folder of any domain; it reaches a domain only through `api.dart` and `routes.dart` |

The pure-Dart package `packages/core/` sits beside the layers. It holds the intake, matching, and shelf-life algorithms (`LineItem`, `Normalizer`, `Matcher`, `ShelfLife`, `ConfidenceGate`), has no Flutter or Firebase imports, and never imports the app or a domain.

All seven business domains under `lib/domains/` and all four non-domain layers (`lib/contracts/`, `lib/platform/`, `lib/ui/`, and `lib/app/`) are built under Epic #766, and `scripts/ci/check_domain_imports.dart` enforces every boundary with zero legacy baseline entries.

A domain folder contains an `api.dart` and a `src/` folder. Add `routes.dart` only when the domain owns screens, and `testing.dart` only when another domain needs a shared fake. A domain has no per-domain `DOMAIN.md` file; this spec and the ADR are the documentation.

## Commands and events

A domain changes another domain's data only by a command, and learns what happened only by an event. The two flows below keep producers independent of recorders.

### Commands go directly to the owner

A command is a call to the owning domain's `api.dart`. The caller waits for the result and handles the outcome.

1. The caller builds a typed command from `lib/contracts/`, for example `AddStockCommand`, with a fresh `operationId`.
2. The caller passes the command to the owning API, for example `InventoryApi.applyStock(command)`.
3. The owner validates the command, applies it under the `operationId`, and returns a typed outcome such as `StockOutcome`.
4. The owner publishes the matching event to the `DomainEventBus` before it returns.

For example, `intake` and `shopping_lists` call `inventory` directly when a scanned item or a bought item becomes stock. The `operationId` makes every stock effect idempotent: applying the same command twice has the same result as applying it once, and `revertEffect(operationId)` undoes exactly that effect.

### History is recorded passively

The `history` domain subscribes to events; producers never import `history`.

1. A domain that changed stock or a list publishes a `DomainEvent` to the `DomainEventBus` in `lib/platform/`, for example `StockConsumed`.
2. The bus awaits every subscriber. A subscriber that fails or is paused is caught and logged, so the user action still returns and the producer stays unaffected.
3. `history` appends the event to `owners/{ownerId}/history`.

Because `publish(event)` awaits its handlers, the Firestore SDK queues the `history` write for offline persistence before the user action returns. Because the bus is fail-soft, a paused or failing `history` never blocks `inventory` or `shopping_lists`.

`history` queries with a single-field `orderBy('occurredAt')` and filters by `type` in Dart, so the design needs no composite index.

## Storage stays private to its domain

A change to the persistence backend must require no change to a contract or to a caller in another domain. Two rules make that hold.

- **Collection paths are private.** A Firestore path belongs only to the `src/` adapter of the domain that owns it, behind its `api.dart`. The paths are declared once, in [registries/domains.yaml](registries/domains.yaml), and appear in no other domain.
- **Contracts carry no storage types.** `lib/contracts/` holds pure Dart only: no database or Firestore types, and no collection path.

New owner-scoped collections use one lowercase word each, directly under the owner: `owners/{ownerId}/inventory`, `owners/{ownerId}/effects`, `owners/{ownerId}/shopping`, `owners/{ownerId}/pending`, `owners/{ownerId}/catalog`, `owners/{ownerId}/candidates`, and `owners/{ownerId}/history`.

The legacy collection `owners/{ownerId}/rawEvents` keeps its name. It is the one place the qualifier `raw` remains, and only because the collection already exists. During the #866 rules rollout, the personal catalog also reads and, when `catalog` writes are denied, writes the legacy `owners/{ownerId}/catalogue` path, while inventory and shopping entries retry with `catalogueId`; both legacy names stay declared in the registry until canonical rules are deployed everywhere.

## Runtime durability and conventional agility

Not everything deserves the same care. You must know which of the two kinds of state you are touching before you change it.

- **Persisted runtime state is durable.** Data that the running app persists, and the real history recorded in it, carries a migration burden for every user. Preserve it faithfully, as git preserves history: never sanitize it, never discard it lightly, and migrate it with an idempotent migration whenever its shape changes.
- **Everything else is convention.** Folder names, file layout, label colors, spec prose, and code that has no persisted state are strictly conventional. They must never slow development down or add ceremony with little value. Change them freely when the change removes coupling, enforces an isolation boundary, or unblocks a planned slice, and otherwise leave them alone.

Every addition, layer, or rename must do one of those three things. If it does none of them, do not add it.

## Neutral vocabulary

The names in code, schemas, collection paths, and contracts outlive the product's current wording, so they must stay neutral. Use the preferred term in the left column. Do not use the term in the right column in new code, schemas, or contracts.

| Use | Not | Because |
|---|---|---|
| `owner`, `ownerId`, `group` | `household`, `family`, `pantry` | The owner of data is a person or a group, whatever the product calls them later |
| `inventory`, `catalog`, `intake`, `history`, `shopping` | Product or marketing names for the same concepts | A pivot in copy must not require renaming code or data |
| `catalog`, `Catalog*`, `SharedCatalog*` | British `catalogue` / `Catalogue*` in new identifiers; inventing a third store name | US spelling is the domain convention (#866); shared surface stays `SharedCatalog*` |
| `events`, `history` | `rawEvents`, `raw` as a qualifier | `raw` adds no meaning in a new name; `rawEvents` is only the legacy collection |
| `core` | `foodsavr_core`, any `foodsavr_` prefix | The project name is temporary and belongs in no identifier |
| One lowercase word per collection | Compound or prefixed collection names | Short owner-scoped names stay private to one adapter and are quick to read |

A term that already exists in persisted data or in a shipped contract keeps its name until an explicit migration renames it; the rule applies to everything new.
