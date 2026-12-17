# Catalog spelling migration

British `catalogue` → US `catalog` for the personal domain landed in
[#866](https://github.com/JoachimTislov/foodsavr/issues/866) /
[#869](https://github.com/JoachimTislov/foodsavr/pull/869). Shared surface
was already US (`SharedCatalog*`).

## Intentional leftovers (transitional)

Keep these until alpha/dev owners have run the client migration and a
removal PR drops dual support ([#870](https://github.com/JoachimTislov/foodsavr/issues/870)):

| Leftover | Why |
|---|---|
| `owners/{ownerId}/catalogue` rules (get/list/delete only) | Client copies then deletes legacy docs |
| `catalogueId` accepted beside `catalogId` in inventory/shopping rules and reads | Field rewrite on sign-in |
| `CatalogPathMigration.legacyCollection = 'catalogue'` and its tests | Migration implementation |
| `/settings/catalogue-review` → `/settings/catalog-review` redirect | Bookmarks |
| Spec/doc “Not” examples naming British `catalogue` / `Catalogue*` | Vocabulary guardrails |

## Removal criterion

Safe to delete the rows above when:

1. No production/alpha owner documents remain under `catalogue` or with
   `catalogueId` (or a one-shot admin script has drained them), and
2. App versions that only write `catalog` / `catalogId` are the floor.

## Audit (post-#869)

Non-transitional British `catalogue` identifiers in app/specs/scripts were
cleared by #869. Remaining hits are the transitional set above plus
historical git history (out of scope).
