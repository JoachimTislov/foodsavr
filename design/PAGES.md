# PAGES — Target End-State Designs (Approval Pack)

**`PAGES` = the future / target end-state designs.** Review every group below before approving `lib/` implementation. All renders live locally inside [renders/](renders/) so this folder is self-contained.

## Flow overview boards

| Flow | Scope | Overview board |
| --- | --- | --- |
| **Adaptive modes (`A11`)** | Dashboard, Shopping, Expiry (+ empty), Inventory, Products, Activity, FAB switcher open | [boards/adaptive-modes.png](renders/boards/adaptive-modes.png) |
| **Adaptive dashboard (`A12`)** | All 6 ADR 0008 module & data combinations | [boards/adaptive-dashboard.png](renders/boards/adaptive-dashboard.png) |
| **Personal & Global products (`C7`, `C8`, `C9`)** | Personal inventory product (in-stock + read-only) <-> Global Catalog Hub <-> Global catalog product (linked + not-owned) | [boards/products.png](renders/boards/products.png) |
| **Add product & batch expiry (`A3`, `A9`)** | Scan barcode -> Global Catalog search -> Manual create -> Quick-date & batch expiry review | [boards/intake.png](renders/boards/intake.png) |
| **Landing, sign-in & catalog entry (`F1`, `C8`)** | Signed-out guest landing -> Email/Google sign-in -> Global Catalog hub -> GTIN product | [boards/auth-entry.png](renders/boards/auth-entry.png) |
| **Settings & licenses (`F3`, `F12`)** | Single-page Settings -> Open-source licenses list -> filtered -> detail | [boards/settings-licenses.png](renders/boards/settings-licenses.png) |
| **Mode switcher config (`F3`, `F13`)** | Inline card -> default -> customized/module-off -> add custom mode -> single-mode collapse | [boards/settings-mode-switcher.png](renders/boards/settings-mode-switcher.png) |
| **Scan & review receipt (`A5`)** | OCR reading / error / offline -> Review uncertain lines -> Catalog Fix sheet -> Add 11 items | [boards/receipt-review.png](renders/boards/receipt-review.png) |
| **Suggested shopping (`B1`)** | 4 explainable suggestions -> Why fact-list sheet -> Approve one / Approve all with Undo | [boards/suggested-shopping.png](renders/boards/suggested-shopping.png) |
| **Meals & recipes (`G1–G8` · Future Registry)** | Week/Month calendar -> Recipes (expiring first) -> Recipe detail & Plan sheet -> Shopping | [boards/meals.png](renders/boards/meals.png) |

> **Interactive PNG Map:** Open [map.html](map.html) in any browser (offline `file://`) to explore every PNG connected with navigation arrows, breakpoint/theme toggles, and declared layout/content inspector. See [MAP.md](MAP.md) and [map.json](map.json).

---

## 1. Adaptive Modes (`A11`)

> **Approved shell chrome (sign-off #1128):** on compact and medium the `ModeFab` and the settings icon are independent floating overlay controls over a full-window, non-blocking body (no blocking top/lower bar houses either); the `ModeFab` opens its menu on tap or long-press. On expanded the left rail owns navigation and Settings footer, with no FAB.

| Mode / State | Breadcrumb | Compact (`390`) | Medium Light (`768`) | Medium Dark (`768`) | Expanded (`1280`) |
| --- | --- | --- | --- | --- | --- |
| **Shopping** | `Dashboard › Shopping` | [compact](renders/pages/modes/shopping/screen.png) | [medium](renders/pages/modes/shopping/screen_medium.png) | [dark](renders/pages/modes/shopping/screen_medium_dark.png) | [expanded](renders/pages/modes/shopping/screen_expanded.png) |
| **Expiry** | `Dashboard › Expiry` | [compact](renders/pages/modes/expiry/screen.png) | [medium](renders/pages/modes/expiry/screen_medium.png) | [dark](renders/pages/modes/expiry/screen_medium_dark.png) | [expanded](renders/pages/modes/expiry/screen_expanded.png) |
| **Expiry (empty)** | `Dashboard › Expiry` | [compact](renders/pages/modes/expiry-empty/screen.png) | [medium](renders/pages/modes/expiry-empty/screen_medium.png) | — | — |
| **Inventory** | `Dashboard › Inventory` | [compact](renders/pages/modes/inventory/screen.png) | [medium](renders/pages/modes/inventory/screen_medium.png) | [dark](renders/pages/modes/inventory/screen_medium_dark.png) | [expanded](renders/pages/modes/inventory/screen_expanded.png) |
| **Products** (`#1241`) | `Dashboard › Products` | [compact](renders/pages/modes/products/screen.png) | [medium](renders/pages/modes/products/screen_medium.png) | [dark](renders/pages/modes/products/screen_medium_dark.png) | [expanded](renders/pages/modes/products/screen_expanded.png) |
| **Activity** | `Dashboard › Activity` | [compact](renders/pages/modes/activity/screen.png) | [medium](renders/pages/modes/activity/screen_medium.png) | — | [expanded](renders/pages/modes/activity/screen_expanded.png) |
| **FAB Switcher open** | `Dashboard › Shopping` | [compact](renders/pages/modes/switcher-open/screen.png) | [medium](renders/pages/modes/switcher-open/screen_medium.png) | [dark](renders/pages/modes/switcher-open/screen_medium_dark.png) | — *(rail replaces FAB)* |

---

## 2. Dashboard Variants (`A12`)

| State | Active modules & data | Breadcrumb | Compact (`390`) | Medium Light (`768`) | Medium Dark (`768`) | Expanded (`1280`) |
| --- | --- | --- | --- | --- | --- | --- |
| **Full** | All core modules ON, filled data | `Dashboard` | [compact](renders/pages/dashboard/full/screen.png) | [medium](renders/pages/dashboard/full/screen_medium.png) | [dark](renders/pages/dashboard/full/screen_medium_dark.png) | [expanded](renders/pages/dashboard/full/screen_expanded.png) |
| **Partial (no expiry)** | `expiryTracking` & `receiptScan` OFF | `Dashboard` | [compact](renders/pages/dashboard/partial-no-expiry/screen.png) | [medium](renders/pages/dashboard/partial-no-expiry/screen_medium.png) | — | [expanded](renders/pages/dashboard/partial-no-expiry/screen_expanded.png) |
| **Single mode** | `inventory` only (FAB collapses) | `Inventory` | [compact](renders/pages/dashboard/single-mode-inventory/screen.png) | [medium](renders/pages/dashboard/single-mode-inventory/screen_medium.png) | — | [expanded](renders/pages/dashboard/single-mode-inventory/screen_expanded.png) |
| **All switchable off** | Read-only `inventoryData` + `dataPortability` | `My data` | [compact](renders/pages/dashboard/all-off-readonly/screen.png) | [medium](renders/pages/dashboard/all-off-readonly/screen_medium.png) | [dark](renders/pages/dashboard/all-off-readonly/screen_medium_dark.png) | [expanded](renders/pages/dashboard/all-off-readonly/screen_expanded.png) |
| **Empty first run** | Core modules ON, 0 items (kickstarters) | `Dashboard` | [compact](renders/pages/dashboard/empty-first-run/screen.png) | [medium](renders/pages/dashboard/empty-first-run/screen_medium.png) | — | [expanded](renders/pages/dashboard/empty-first-run/screen_expanded.png) |
| **Empty & all off** | 0 items, all switchable modules OFF | `My data` | [compact](renders/pages/dashboard/empty-all-off/screen.png) | [medium](renders/pages/dashboard/empty-all-off/screen_medium.png) | — | — |

---

## 3. Personal (`inventory`) & Global (`catalog`) Products (`C7`, `C8`, `C9`)

| Screen / State | Breadcrumb | Compact (`390`) | Medium Light (`768`) | Medium Dark (`768`) | Expanded (`1280`) |
| --- | --- | --- | --- | --- | --- |
| **Personal product: in stock** (`C7`) | `Dashboard › Inventory › TINE Lettmelk 1 l` | [compact](renders/pages/products/personal/in-stock/screen.png) | [medium](renders/pages/products/personal/in-stock/screen_medium.png) | [dark](renders/pages/products/personal/in-stock/screen_medium_dark.png) | [expanded](renders/pages/products/personal/in-stock/screen_expanded.png) |
| **Personal product: read-only floor** (`C7`) | `My data › TINE Lettmelk 1 l` | [compact](renders/pages/products/personal/readonly/screen.png) | [medium](renders/pages/products/personal/readonly/screen_medium.png) | — | — |
| **Global catalog hub: products** (`C8`) | `Dashboard › Catalog` | [compact](renders/pages/products/catalog-browse/products/screen.png) | [medium](renders/pages/products/catalog-browse/products/screen_medium.png) | [dark](renders/pages/products/catalog-browse/products/screen_medium_dark.png) | [expanded](renders/pages/products/catalog-browse/products/screen_expanded.png) |
| **Global catalog hub: no match** (`C8`) | `Dashboard › Catalog` | [compact](renders/pages/products/catalog-browse/empty/screen.png) | [medium](renders/pages/products/catalog-browse/empty/screen_medium.png) | — | — |
| **Global catalog product: owned** (`C9`) | `Dashboard › Catalog › TINE Lettmelk 1,2% 1 l` | [compact](renders/pages/products/catalog/linked/screen.png) | [medium](renders/pages/products/catalog/linked/screen_medium.png) | [dark](renders/pages/products/catalog/linked/screen_medium_dark.png) | [expanded](renders/pages/products/catalog/linked/screen_expanded.png) |
| **Global catalog product: not owned** (`C9`) | `Dashboard › Catalog › Oatly Havredrikk 1 l` | [compact](renders/pages/products/catalog/not-owned/screen.png) | [medium](renders/pages/products/catalog/not-owned/screen_medium.png) | — | [expanded](renders/pages/products/catalog/not-owned/screen_expanded.png) |

Catalog kinds beyond products are tracked on [#1029](https://github.com/JoachimTislov/foodsavr/issues/1029). This pack designs the products hub and product detail only.

The dedicated **Personal Products** tab (`/dashboard/products`, `Dashboard › Products`, #1241) is a first-class `A11` mode shown above: it lists the owner's base products from the personal catalog — including zero-stock products — with search, a category filter, and a read-only stock badge per row. It carries no expiry dates, expiry-status filters, or batch editing; those stay on the Expiry (`/dashboard/expiry`) and inventory surfaces, and each row links into the personal product detail (`C7`) for stock instances. It is toggleable and orderable in the `F13` mode switcher like every other predefined mode. Widgetbook covers it under `Products / PersonalProductsView` in all window sizes and themes.

---

## 3b. Entry, Intake & Batch Expiry (`F1`, `A3`, `A9`)

| Screen / State | Breadcrumb | Compact (`390`) | Medium Light (`768`) | Medium Dark (`768`) | Expanded (`1280`) |
| --- | --- | --- | --- | --- | --- |
| **Landing & sign-in** (`F1`) | `LettMat` / `LettMat › Sign in` | [landing](renders/pages/auth/entry/landing/screen.png) · [sign-in](renders/pages/auth/entry/signin/screen.png) | [landing](renders/pages/auth/entry/landing/screen_medium.png) · [sign-in](renders/pages/auth/entry/signin/screen_medium.png) | [dark](renders/pages/auth/entry/landing/screen_medium_dark.png) | [landing](renders/pages/auth/entry/landing/screen_expanded.png) · [sign-in](renders/pages/auth/entry/signin/screen_expanded.png) |
| **Add product & scan** (`A3`) | `Dashboard › Inventory › Add product` | [scan](renders/pages/intake/add-product/scan/screen.png) · [catalog](renders/pages/intake/add-product/catalog-search/screen.png) · [manual](renders/pages/intake/add-product/manual/screen.png) · [denied](renders/pages/intake/add-product/camera-denied/screen.png) | [scan](renders/pages/intake/add-product/scan/screen_medium.png) · [catalog](renders/pages/intake/add-product/catalog-search/screen_medium.png) | [dark](renders/pages/intake/add-product/catalog-search/screen_medium_dark.png) | [scan](renders/pages/intake/add-product/scan/screen_expanded.png) · [catalog](renders/pages/intake/add-product/catalog-search/screen_expanded.png) |
| **Register & batch expiry** (`A9`) | `Dashboard › Expiry › Register expiry` | [capture](renders/pages/intake/batch-expiry/capture/screen.png) · [review](renders/pages/intake/batch-expiry/review/screen.png) | [capture](renders/pages/intake/batch-expiry/capture/screen_medium.png) · [review](renders/pages/intake/batch-expiry/review/screen_medium.png) | [dark](renders/pages/intake/batch-expiry/review/screen_medium_dark.png) | [capture](renders/pages/intake/batch-expiry/capture/screen_expanded.png) · [review](renders/pages/intake/batch-expiry/review/screen_expanded.png) |

---

## 4. Single-Page Settings, Open-Source Licenses & Mode Switcher Config (`F3`, `F12`, `F13`)

| Screen / State | Breadcrumb | Compact (`390`) | Medium Light (`768`) | Medium Dark (`768`) | Expanded (`1280`) |
| --- | --- | --- | --- | --- | --- |
| **Settings (single-page)** (`F3`) | `Dashboard › Settings` | [compact](renders/pages/settings/settings/default/screen.png) | [medium](renders/pages/settings/settings/default/screen_medium.png) | [dark](renders/pages/settings/settings/default/screen_medium_dark.png) | [expanded](renders/pages/settings/settings/default/screen_expanded.png) |
| **Licenses: list** (`F12`) | `Dashboard › Settings › Open-source licenses` | [compact](renders/pages/settings/licenses/list/screen.png) | [medium](renders/pages/settings/licenses/list/screen_medium.png) | [dark](renders/pages/settings/licenses/list/screen_medium_dark.png) | [expanded (split)](renders/pages/settings/licenses/list/screen_expanded.png) |
| **Licenses: filtered** (`F12`) | `Dashboard › Settings › Open-source licenses` | [compact](renders/pages/settings/licenses/filtered/screen.png) | [medium](renders/pages/settings/licenses/filtered/screen_medium.png) | — | — |
| **Licenses: detail** (`F12`) | `… › Open-source licenses › go_router` | [compact](renders/pages/settings/licenses/detail/screen.png) | [medium](renders/pages/settings/licenses/detail/screen_medium.png) | [dark](renders/pages/settings/licenses/detail/screen_medium_dark.png) | — *(inline in split)* |
| **Mode switcher: default** (`F13`) | `Dashboard › Settings › Mode switcher` | [compact](renders/pages/settings/mode-switcher/default/screen.png) | [medium](renders/pages/settings/mode-switcher/default/screen_medium.png) | [dark](renders/pages/settings/mode-switcher/default/screen_medium_dark.png) | [expanded](renders/pages/settings/mode-switcher/default/screen_expanded.png) |
| **Mode switcher: customized** (`F13`) | `Dashboard › Settings › Mode switcher` | [compact](renders/pages/settings/mode-switcher/customized/screen.png) | [medium](renders/pages/settings/mode-switcher/customized/screen_medium.png) | — | [expanded](renders/pages/settings/mode-switcher/customized/screen_expanded.png) |
| **Mode switcher: add custom** (`F13`) | `Dashboard › Settings › Mode switcher` | [compact sheet](renders/pages/settings/mode-switcher/add-custom/screen.png) | [medium dialog](renders/pages/settings/mode-switcher/add-custom/screen_medium.png) | [dark dialog](renders/pages/settings/mode-switcher/add-custom/screen_medium_dark.png) | — |
| **Mode switcher: single-mode** (`F13`) | `Dashboard › Settings › Mode switcher` | [compact](renders/pages/settings/mode-switcher/single-mode/screen.png) | [medium](renders/pages/settings/mode-switcher/single-mode/screen_medium.png) | — | — |

The `F13` list covers all predefined modes — Dashboard (pinned root), Shopping, Expiry, Inventory, **Products** (#1241), and secondary Activity — each toggleable and orderable.

---

## 5. Ported Ingestion, Suggested Shopping & Future Global Registry Flows (`A5`, `B1`, `G1–G8`)

Ported from legacy `stitch/next/` onto the single canonical `adaptiveShell` (`AppBreadcrumbs` + `ModeFab` / expanded left rail); legacy `stitch/` is retired.

| Screen / State | Breadcrumb | Compact (`390`) | Medium (`768`) | Expanded (`1280`) |
| --- | --- | --- | --- | --- |
| **Scan receipt: reading / error / offline** (`A5`) | `Dashboard › Scan receipt` | [reading](renders/pages/receipt/reading/reading/screen.png) · [error](renders/pages/receipt/reading/error/screen.png) · [offline](renders/pages/receipt/reading/offline/screen.png) | [medium](renders/pages/receipt/reading/reading/screen_medium.png) | — |
| **Review receipt: check / fix / resolved** (`A5`) | `Dashboard › Review receipt` | [check](renders/pages/receipt/review/check/screen.png) · [fix](renders/pages/receipt/review/fix/screen.png) · [resolved](renders/pages/receipt/review/resolved/screen.png) | [medium](renders/pages/receipt/review/check/screen_medium.png) | [check](renders/pages/receipt/review/check/screen_expanded.png) · [fix](renders/pages/receipt/review/fix/screen_expanded.png) |
| **Suggested shopping: suggested / why / approved / all** (`B1`) | `Dashboard › Shopping` | [suggested](renders/pages/shopping/suggestions/suggested/screen.png) · [why](renders/pages/shopping/suggestions/why/screen.png) · [approved](renders/pages/shopping/suggestions/approved/screen.png) | [medium](renders/pages/shopping/suggestions/suggested/screen_medium.png) | [suggested](renders/pages/shopping/suggestions/suggested/screen_expanded.png) · [why](renders/pages/shopping/suggestions/why/screen_expanded.png) |
| **Meals calendar: week / month / planned** (`G1–G2`) | `Dashboard › Meals` | [week](renders/pages/meals/calendar/week/screen.png) · [month](renders/pages/meals/calendar/month/screen.png) · [planned](renders/pages/meals/calendar/planned/screen.png) | [medium](renders/pages/meals/calendar/week/screen_medium.png) | [week](renders/pages/meals/calendar/week/screen_expanded.png) · [dark](renders/pages/meals/calendar/week/screen_expanded_dark.png) |
| **Recipes list & detail / plan** (`G3–G8`) | `Dashboard › Meals › Recipes` | [list](renders/pages/meals/recipes/list/screen.png) · [detail](renders/pages/meals/recipe/detail/screen.png) · [plan](renders/pages/meals/recipe/plan/screen.png) | — | [list](renders/pages/meals/recipes/list/screen_expanded.png) · [detail](renders/pages/meals/recipe/detail/screen_expanded.png) |
