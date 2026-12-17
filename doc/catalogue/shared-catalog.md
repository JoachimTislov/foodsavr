# Personal vs shared catalog

The `catalogue` domain (folder / ADR id still British) owns **two** stores in
one ADR 0013 domain — prefer two APIs over a second domain unless an owner
ADR says otherwise (#867).

| Store | Audience | API | Key | Provenance |
|---|---|---|---|---|
| **Personal catalogue** (legacy spelling) | One owner | `CatalogueApi` / `CatalogueEntry` | Document id at `owners/{ownerId}/catalogue` | Optional `source` string |
| **Shared catalog** (US spelling) | Everyone | `SharedCatalogApi` / `SharedCatalogRecord` | **GTIN** | **Required** `sourceId` + `confidence` |

New shared-surface identifiers use US **`catalog`**. Migrating the domain
folder, label, personal types, and Firestore path `catalogue` → `catalog` is
[#866](https://github.com/JoachimTislov/foodsavr/issues/866).

No prices or promotions in either. Stock/expiry stay in inventory.

## Naming (use / not) — until the spelling migration

| Use | Not |
|---|---|
| shared catalog, `SharedCatalog*` | shared catalogue, `SharedCatalogue*`, product catalog |
| personal catalogue, `CatalogueApi` (for now) | inventing a third name for the personal store |

## Responsibilities

### Personal catalogue

- Owner-scoped registry of products this household registered.
- Personal CRUD (`listPersonal` / `savePersonal` / `deletePersonal`) always
  available; not gated by the shared-catalog feature module.
- Barcode lookup that uses personal entries, then external providers (e.g.
  Open Food Facts), remains available when the shared module is off.

### Shared catalog

- GTIN-keyed grocery facts for everyone, always with provenance.
- Enrichment / SQL jobs ([#863](https://github.com/JoachimTislov/foodsavr/issues/863))
  write into this store from ops/CLI and **do not** require the end-user
  feature module.
- App shell **browse / present** of shared GTIN facts (and of the transitional
  global registry UI below) is gated by the ADR 0008 module `sharedCatalog`
  (`module_shared_catalog`).

## Legacy global-registry disposition (#867)

`CatalogueApi` still exposes the transitional FoodSavr global registry:

- `listGlobal`, `OwnerId('global')`
- `submitGlobalCandidate` / `listReviewQueue` / `reviewCandidate`

**Decision (for now):** keep that path in the same catalogue domain and treat
it as a **publication / review feed into** the shared catalog — not a third
store and not a second ADR domain.

| Surface | Gate |
|---|---|
| Global / shared **browse & present** UI (`/dashboard/registry`, essentials picker, suggest-for-global button, kickstart “browse products”) | Feature module `sharedCatalog` |
| Admin **approve / manage** candidates (`/settings/catalogue-review`, `roles/admins`) | Firebase admin role only — **orthogonal** to `sharedCatalog` ([#862](https://github.com/JoachimTislov/foodsavr/issues/862) defers a full admin dashboard) |
| Enrichment / seed CLI | Ungated by the end-user module |

When `sharedCatalog` is **off**: personal catalogue and non-shared barcode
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

`dart run scripts/catalogue/seed_shared_catalog.dart --fixture|--off|--matvaretabellen`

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
| `lib/domains/catalogue/api.dart` | `CatalogueApi` (personal + transitional global) + `SharedCatalogApi` |
| `lib/domains/catalogue/src/memory_shared_catalog_api.dart` | In-memory shared adapter |
| `specs/registries/feature-modules.yaml` | `sharedCatalog` module declaration |
