# Personal vs shared catalog

The `catalog` domain owns **two** stores in one ADR 0013 domain — prefer two
APIs over a second domain unless an owner ADR says otherwise (#867). Spelling
is US `catalog` / `Catalog*` everywhere after [#866](https://github.com/JoachimTislov/foodsavr/issues/866).

| Store | Audience | API | Key | Provenance |
|---|---|---|---|---|
| **Personal catalog** | One owner | `CatalogApi` / `CatalogEntry` | Document id at `owners/{ownerId}/catalog` | Optional `source` string |
| **Shared catalog** | Everyone | `SharedCatalogApi` / `SharedCatalogRecord` | **GTIN** | **Required** `sourceId` + `confidence` |

No prices or promotions in either. Stock/expiry stay in inventory.

## Naming (use / not)

| Use | Not |
|---|---|
| catalog, `Catalog*`, `SharedCatalog*` | British `catalogue` / `Catalogue*` in new identifiers |
| personal catalog, `CatalogApi` | inventing a third name for the personal store |
| shared catalog, `SharedCatalog*` | product catalog, `SharedCatalogue*` |

## Responsibilities

### Personal catalog

- Owner-scoped registry of products this household registered.
- Personal CRUD (`listPersonal` / `savePersonal` / `deletePersonal`) always
  available; not gated by the shared-catalog feature module.
- Barcode lookup that uses personal entries, then external providers (e.g.
  Open Food Facts), remains available when the shared module is off.
- Idempotent client migration copies legacy `owners/{ownerId}/catalogue` into
  `catalog` and rewrites `catalogueId` → `catalogId` on inventory/shopping
  docs (#866).

### Shared catalog

- GTIN-keyed grocery facts for everyone, always with provenance.
- Enrichment / SQL jobs ([#863](https://github.com/JoachimTislov/foodsavr/issues/863))
  write into this store from ops/CLI and **do not** require the end-user
  feature module.
- App shell **browse / present** of shared GTIN facts (and of the transitional
  global registry UI below) is gated by the ADR 0008 module `sharedCatalog`
  (`module_shared_catalog`).

## Legacy global-registry disposition (#867)

`CatalogApi` still exposes the transitional FoodSavr global registry:

- `listGlobal`, `OwnerId('global')`
- `submitGlobalCandidate` / `listReviewQueue` / `reviewCandidate`

**Decision (for now):** keep that path in the same catalog domain and treat
it as a **publication / review feed into** the shared catalog — not a third
store and not a second ADR domain.

| Surface | Gate |
|---|---|
| Global / shared **browse & present** UI (`/dashboard/registry`, essentials picker, suggest-for-global button, kickstart “browse products”) | Feature module `sharedCatalog` |
| Admin **approve / manage** candidates (`/settings/catalog-review`, `roles/admins`) | Firebase admin role only — **orthogonal** to `sharedCatalog` ([#862](https://github.com/JoachimTislov/foodsavr/issues/862) defers a full admin dashboard) |
| Enrichment / seed CLI | Ungated by the end-user module |

When `sharedCatalog` is **off**: personal catalog and non-shared barcode
flows work; shared/global present UI is unreachable for a normal user.

When **on**: shared/global read and present follow product rules; write /
approve still need `roles/admins` where review applies.

Later work may merge global-registry documents into `SharedCatalogRecord` rows;
until then both APIs coexist and the module keeps unfinished present UX
kill-switchable (prefer production Remote Config `module_shared_catalog`
off until present UX is ready).

## Shared catalog model

Canonical key: **GTIN**. Fields: name (required), brand, category, netContent,
unit, provenance (required).

Enrichment jobs (#863) write into the shared catalog. Matvaretabellen has no
EAN — reference/nutrition only, never invent GTINs.

## Seed

`dart run scripts/catalog/seed_shared_catalog.dart --fixture|--off|--matvaretabellen`

Fixture seed: `assets/seed/shared_catalog_seed.json` (`sourceId: fixture` only).

## Feature module

| Id | Remote Config | Gates |
|---|---|---|
| `sharedCatalog` | `module_shared_catalog` | App present/browse of shared + transitional global registry; not personal CRUD, not admin review, not enrichment CLI |

Wired constant: `FeatureModuleIds.sharedCatalog`.

## Code map

| Path | Role |
|---|---|
| `lib/contracts/shared_catalog.dart` | `Gtin`, `SharedCatalogProvenance`, `SharedCatalogRecord` |
| `lib/contracts/shared_catalog_command.dart` | Command, outcome, event |
| `lib/domains/catalog/api.dart` | `CatalogApi` (personal + transitional global) + `SharedCatalogApi` |
| `lib/domains/catalog/src/memory_shared_catalog_api.dart` | In-memory shared adapter |
| `lib/domains/catalog/src/catalog_path_migration.dart` | Idempotent `catalogue` → `catalog` path + field rewrite |
| `specs/registries/feature-modules.yaml` | `sharedCatalog` module declaration |

## Spelling migration

See [spelling-migration.md](spelling-migration.md) for transitional leftovers and #870.
