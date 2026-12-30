# Architecture

## Current state (absorbed from code @ aaea4bc8)

Flutter/Firebase app with bounded domains and four non-domain layers (see [domains.md](domains.md) and [ADR 0013](decisions/0013-bounded-domains-and-contract-isolation.md)):

- **Domains** (`lib/domains/`) — `intake`, `catalog`, `inventory`, `shopping_lists`, `history`, `suggestions`, and `insights`. Each domain owns its data and reaches another domain only through that domain's `api.dart`.
- **Contracts** (`lib/contracts/`) — pure-Dart IDs, snapshots, commands, outcomes, events, and route intents.
- **Platform** (`lib/platform/`) — authentication, owner resolution, `FeatureModuleScope`, `DomainEventBus`, local storage, and export/erasure runners.
- **Design system** (`lib/ui/`) — Material 3 configuration, theme, and adaptive layout.
- **Composition shell** (`lib/app/`) — router, dashboard, navigation, and settings.
- **Adaptive layout** (`lib/ui/adaptive_layout.dart`, re-exported from `lib/constants/adaptive_layout.dart`) — Material 3 window size classes: compact (<600 dp) and medium (600-839) use the floating `ModeFab`; expanded (>=840) uses a navigation rail with labels beside icons; expanded windows show list and detail side by side (`MasterDetailLayout`) and cap page content at a readable width.
- **Shared core** (`packages/core/`) — pure Dart package: `line_item.dart`, `normalizer.dart`, `matcher.dart`, `shelf_life.dart`, `confidence_gate.dart`, `pipeline.dart`. Wired into receipt OCR and Rema/loyalty import through `lib/services/ingestion_pipeline.dart` (#192); live barcode scans resolve exact codes directly via `CatalogApi.lookupBarcode` and estimate expiry with `ObservedShelfLife`.
- Legacy screens and models still live in `lib/views/`, `lib/widgets/`, `lib/services/`, and `lib/models/`. `lib/models/` holds plain data classes; it is not the domain layer.

Working features: inventory and shopping lists, Open Food Facts enrichment, ML Kit barcode scanning, OCR expiry scanning, receipt ingestion via `receipt_recognition`, Rema third-party integration, the chain-agnostic BFF client, loyalty cards, and the Trumf BFF-backed adapter.

## Target architecture (spec-ahead)

Vision: FoodSavr is an adapter, not a duplicate architecture — normalize any food input into a unified LineItem, then auto-generate grocery lists with zero-to-one user interactions.

1. **Universal ingestion pipeline** — receipts, loyalty APIs (Rema/Coop/Trumf), order systems, recipes, barcodes, free text → LineItem via `core` (normalization → fuzzy matching → shelf-life inference → confidence-based confirmation).
2. **Thin in-app agent** — orchestrates existing services; no parallel logic.
3. **Remote MCP server** — streamable HTTP, OAuth 2.1, exposing `ingest_receipt`, `read_orders`, `generate_shopping_list` (#171); logic shared with the app via `core`.
4. **Hybrid event log and CRUD** — data derived from raw sources flows inbox → ordered domain events → read-only projections; only user-authored data is CRUD. A Dart worker on Cloud Run (co-located with the MCP server) runs the pipeline and projectors. See [ADR 0005](decisions/0005-hybrid-event-log-and-crud.md).
5. **Feature modules and entitlements** ([ADR 0008](decisions/0008-feature-modules-entitlements-and-plans.md)) — every capability is a module in a bundled catalog ([registries/feature-modules.yaml](registries/feature-modules.yaml), shape [schemas/feature-registry.schema.json](schemas/feature-registry.schema.json)). A resolver decides which modules are enabled (order in the ADR); plan state is [contracts/entitlement.schema.json](contracts/entitlement.schema.json), with RevenueCat as the source of truth.
6. **Legal documents per environment** ([ADR 0009](decisions/0009-legal-documents-per-environment.md)) — one manifest per environment ([schemas/legal-documents.schema.json](schemas/legal-documents.schema.json)) feeds both the app and the environment's landing page (#371); acceptance is versioned per user.
7. **Bounded domains** ([domains.md](domains.md), [ADR 0013](decisions/0013-bounded-domains-and-contract-isolation.md)) — seven business domains under `lib/domains/` (declared in [registries/domains.yaml](registries/domains.yaml)) that reach each other only through typed commands and events, plus four non-domain layers: `lib/contracts/` (pure Dart), `lib/platform/`, `lib/ui/`, and `lib/app/` — all four built (#766).

## Boundaries

- `core` (`packages/core/`) is pure Dart, no Flutter or Firebase imports; both the app and MCP server depend on it, never the reverse.
- A Firestore collection path is private to the `src/` adapter of the domain that owns it. `lib/contracts/` holds no database type and no collection path, so a backend change stays inside one domain (ADR 0013).
- Firestore collections: owner-scoped data under `owners/{ownerId}/` — `inventory` (quantity and expiry on inventory entries, #820), `shopping`, `history`, `pending`; the legacy `products` collection is catalog identity only (#819). Users, recipes, meals, and groups remain unbuilt (#195–#197).
- Feature call sites ask the module resolver, never a plan, a flag or RevenueCat directly (ADR 0008).
- Firestore rules are tracked in `firestore.rules`; CI tests that file in the Firestore emulator. Live web deploys release the tracked file through the Firebase Rules API when a Google access token is available, otherwise `firebase deploy --only firestore:rules`; a rules failure prints the Firebase response and fails the deploy. The deploy identity needs `roles/firebaserules.admin` from `./foodsavr setup infra gcp --env <environment> --apply`; the `./foodsavr deploy rules` bypass remains supported ([ADR 0010](decisions/0010-track-firestore-rules-during-test-phase.md), #897, superseding #165/#185).
