# Data Model

## Built (absorbed from code @ 2d63a98b)

- Firestore collections: `products` (catalog identity), `collections`, and `users/{uid}/settings/preferences` (per-account `UserPreferences`: `expiringSoonDays`, `defaultInventoryId`, `moveBoughtImmediately`, `hiddenModules`, `actionEdge`, `shownDashboardActions`, `showModeButton`, `modeSwitcher`, `customModes`, `currentModeId`; user-authored CRUD per ADR 0005, cached locally, written with merge so a group (#197) can later hold shared defaults overridden per key). Owner-scoped stock and shopping entries live at `owners/{ownerId}/inventory` and `owners/{ownerId}/shopping`.
- Stock is `InventoryEntry` at `owners/{ownerId}/inventory`. Quantity and expiry live on those entries. The product list, dashboard, expiry review, select-products and collection detail read them through `InventoryEntryApi`; screens use the in-memory `StockedProduct` view (#819, PR #832). The product document is catalog identity only and carries no quantity or expiry (#820, PR #838).
- The personal Products tab (`/dashboard/products`, `PersonalProductsView`, #1241) lists the owner's base products from `owners/{ownerId}/catalog` via `CatalogApi.listPersonal` (legacy `products` fallback included), including products with zero stock. It shows only a read-only stock-unit summary projected from inventory and links into `ProductDetailView` for stock instances; it carries no expiry dates, expiry-status filters, or batch editing. `ExpiryEntry` is an inventory-side projection type in `lib/models/expiry_entry.dart`, not part of `Product`.
- Shopping-list entries are `ShoppingListEntry` documents at `owners/{ownerId}/shopping` (`ShoppingListsApi`; entry ids are `ListEntryId`). A product-backed entry embeds catalog facts; a free-text entry stores its typed name. An idempotent client migration copies legacy shopping-list `collections` (`productIds` and `textItems`) into those entries (#712). Current shopping-list screens still load `collections` documents of type `shoppingList`. Bought items move into inventory (`lib/services/bought_items_service.dart`), on "Done shopping" or at once (`moveBoughtImmediately`); while expiry tracking is on they get an estimated expiry, and while it is off the new stock stays undated. Ticks awaiting "Done shopping" are kept on the device.
- Domain models in `lib/models/` — plain data classes with `toJson`/`fromJson`, registered via DI repositories (`i_product_repository`, `i_collection_repository`, …).
- Offline-first Firestore (#348): persistence is on for every platform, with multi-tab sync on web (`lib/register_module.dart`). Product and collection writes return once acknowledged or after a short wait while queued offline; `SyncStatus` counts unacknowledged writes for the pending-sync banner. Open Food Facts lookups time out and report offline instead of not found; an offline scan saves a placeholder product and queues its lookup (`BarcodeLookupQueue`, local preferences), replayed by `OfflineSync` on start, resume, and every 30 s.
- `core` defines the universal `LineItem` (`packages/core/lib/src/line_item.dart`) — the canonical normalized format for any food input.

## Product lifecycle and purchase metadata (#325)

All fields are optional, so documents written before them still load; an unset field is left out of the document. The shape is in [schemas/product.schema.json](schemas/product.schema.json).

- **Timestamps.** `createdAt` and `updatedAt` are set by `ProductRepository` from the client clock, in UTC, stored as ISO 8601 strings like every other product time. A create stamps both; every edit, including stock changes, stamps `updatedAt` and never rewrites `createdAt`. Client time is chosen over a server timestamp because writes are offline-first: a queued write keeps the time it was made, the saved product carries its times at once, and the stored type matches the model. Server receive time belongs to the event inbox (`receivedAt`, ADR 0005).
- **Source.** `source` is how the product was first added, stored as an `IngestionSource` name: the product form saves `freeText` (typed by the user), a barcode scan `barcode`; a form prefilled from a draft keeps the draft's source. An edit keeps it. A name this version does not know reads as unset.
- **Price.** `price` is the unit price of the latest purchase, in major units of `currency` (24.9 is 24.90 NOK); a receipt line total is divided by its quantity. A price needs a `currency`.
- **Currency.** `currency` is an ISO 4217 code: the one the source names, else the device locale's currency.
- **Purchase.** `purchasedAt` and `store` (a name and, when the source names one, the chain's store id) describe the latest purchase.

Part 1 sets the timestamps on every write and `source` on the form and barcode paths. Receipt and loyalty-import metadata (`source`, `purchasedAt`, `store`, `price`, `currency`) is part 2 of #325.

## Expiry is storage-bound (#118)

An expiry date is only valid in storage: it belongs to a stored inventory batch (a product instance in a storage location), never to the product itself. A product entry is informational only — a catalog record — and is not reflective of a real, physical product. Real, consumable instances can be consumed and do not inherently expire; expiry arises from storage conditions, not from the product. Product documents therefore carry no `expiryDate`; expiry is set per stored batch, and the UI never offers an expiry field on the product itself.

## Shapes (authoritative, per ADR 0004)

Field-level truth lives in JSON Schemas validated against code by `scripts/ci/check_shape_sync.dart` in CI:

- [schemas/line-item.schema.json](schemas/line-item.schema.json) — anchor `packages/core/lib/src/line_item.dart`
- [schemas/product.schema.json](schemas/product.schema.json) — anchor `lib/models/product_model.dart`
- [schemas/collection.schema.json](schemas/collection.schema.json) — anchor `lib/models/collection_model.dart`

## Spec-ahead (unimplemented)

Per #212, the bullets below are this spec's own spec-ahead sections, not built behavior:

- Meal plans, recipes, and groups/family collections as Firestore collections covered by owner/group rules (#195, #196, #197).
- Offline sync beyond the Firestore cache: conflict handling and a Playwright offline-reload check (#348 acceptance), research in #115 and #116.
- Hybrid persistence per [ADR 0005](decisions/0005-hybrid-event-log-and-crud.md): raw inbox ([contracts/raw-event.schema.json](contracts/raw-event.schema.json)), ordered domain events ([contracts/domain-event.schema.json](contracts/domain-event.schema.json)), read-only projections (inventory, consumption, shopping list, activity), and CRUD only for user-authored data. `products` splits into a derived inventory projection and a user-authored catalog. Registering a product and scanning a barcode write a catalog entry and inventory batches.
- Transition phase ([ADR 0005](decisions/0005-hybrid-event-log-and-crud.md#transition-phase-inbox-first)): until the worker exists, the client writes create-only `owners/{uid}/rawEvents/{source:provider:externalId}` documents for `consumed` and `discarded` commands (and `dismissed`, which compensates an undone one) in the same batch as the `products` edit. `products` stays the read model, and no `events` or projection data exists yet. External raw payloads are no longer written ([ADR 0013](decisions/0013-bounded-domains-and-contract-isolation.md), D5 and D9): receipt records stay session-only, and the legacy `rawEvents` receipt documents remain readable.
- Entitlement state per user ([contracts/entitlement.schema.json](contracts/entitlement.schema.json), [ADR 0008](decisions/0008-feature-modules-entitlements-and-plans.md)): plan from RevenueCat, Plus picks, one-time trials, the active-inventory selection after a downgrade, and household role. A trusted, client-unwritable copy of the plan arrives with Blaze for cloud modules.
- Legal acceptance records per user and document version, a self-declared age (18 or older) per account and guardian consent records for members aged 13 to 17 ([schemas/legal-documents.schema.json](schemas/legal-documents.schema.json) `$defs.acceptance`, `$defs.ageDeclaration`, `$defs.guardianConsent`, [ADR 0009](decisions/0009-legal-documents-per-environment.md)); append-only, except a guardian consent's `withdrawnAt`, which is set once on withdrawal (rule in the contract).
- Composite indexes are declared in `firestore.indexes.json` and deployed by Terraform; none are needed today (the equality-only queries use single-field indexes).

Sync sessions: a model file's claims are checked against `lib/models/` and `packages/core/lib/src/line_item.dart`. Items above under "Spec-ahead" are contract decisions, not drift.
