# Ordered Delivery PR Plan — Current `WIDGETS` -> Approved `PAGES`

Linear, independently mergeable PR stack to bring `lib/` from current `WIDGETS` ([WIDGETS.md](WIDGETS.md)) to the approved `PAGES` ([PAGES.md](PAGES.md)) using Widgetbook parity verification ([WIDGETBOOK_PLAN.md](WIDGETBOOK_PLAN.md)).

> **Gate:** The owner accepted `design/` on December 24, 2026. PR 0 and PR 1 have landed. PR 2–PR 11 may proceed with cost-efficient models (GLM Flash on Mistral Vibe, or Gemini Hydrogen on Antigravity).

---

## PR 0 — Owner Approval Gate: Design Standard, Runnable Source & Target `PAGES` *(landed)*

- **Scope:** Commit `design/` (standard, `PAGES`, `WIDGETS`, Widgetbook plan, PR plan, runnable `design/src/` builder, and 82 generated PNGs in `design/renders/`). No `lib/` or `pubspec.yaml` changes.
- **Files:** `design/**`
- **Door / Blast Radius:** Two-way / Low (docs & static design sources only).
- **Acceptance criteria:**
  - Owner signs off on `A11`, `A12`, `C7`, `C9`, `F3`, `F12`, and `F13` renders in [PAGES.md](PAGES.md).
  - Owner confirms global `mode` architecture (v1 predefined -> v2 state-constrained custom modes -> future v3 composable Custom View / Screen contract shared with agentic AI).

---

## PR 1 — Widgetbook Harness & Baseline `WIDGETS` Catalog *(landed)*

- **Scope:** Add `widgetbook` dev dependency, `tool/widgetbook/main.dart`, Theme (`AppTheme`), Locale (`en`/`nb`), Breakpoint (`AdaptiveLayout`), and ADR 0008 `FeatureModuleScope` addons, plus `DesignComparisonFrame` rendering current `WIDGETS` side-by-side with `design/renders/` targets.
- **Files:** `pubspec.yaml` (`dev_dependencies`), `Makefile` (`widgetbook` target), `tool/widgetbook/**`, `test/widgetbook/widgetbook_smoke_test.dart`
- **Acceptance criteria:**
  - `flutter run -t tool/widgetbook/main.dart -d chrome` launches with zero Firebase init and displays all 5 core categories (`Shell`, `Dashboard`, `Lists`, `Products`, `Settings`).
  - Theme (`Light`/`Dark`), Locale (`en`/`nb`), and Viewport (`390`/`768`/`1280`) knobs rebuild live widgets cleanly.
  - `test/widgetbook/widgetbook_smoke_test.dart` passes in `make check` with zero overflow errors; release web build does not bundle `widgetbook`.

---

## PR 2 — `AppBreadcrumbs` Mode Paths & Compact Nested Trail

- **Scope:** Extend `AppBreadcrumbs` to support root mode labels (`Dashboard`, `Inventory`, `Catalog`, `My data`), compact inline trail when nested (`<= 3` segments), full-width `1px` bottom divider on medium/expanded, and segment keys for `catalog`, `licenses`, and `mode-switcher`.
- **Files:** `lib/widgets/common/app_breadcrumbs.dart`, `assets/translations/en.json`, `assets/translations/nb.json`, `test/widgets/common/app_breadcrumbs_test.dart`, `tool/widgetbook/stories/shell_stories.dart`
- **Acceptance criteria:**
  - Medium (`768`) and expanded (`1280`) match `design/renders/pages/modes/*` breadcrumb bar geometry (`minHeight >= 40px`, bottom divider, link hover/focus underline).
  - Compact (`390`) displays inline trail only when nested (`crumbs.length > 1`) without wrapping on 3-segment paths.
  - `en` and `nb` translations pass `make locale-check` and widget tests.

---

## PR 3 — Global `mode` State, `ModeFab` & `AdaptiveShell` Breakpoint Shift (Rail Starts at Expanded `840+`)

- **Scope:** Introduce the global `mode` state holder (representing a combination of module/widget state, designed cleanly so future agent-generated views can target the same `mode` state), implement `ModeFab` (floating tonal extended pill + popover with counts, *More views*, left/right edge support, automatic collapse when `<= 1` mode, scroll-tuck peek, and Functionality permanent hide), and update `MainNavigationView` so compact & medium use `ModeFab` + `AppBreadcrumbs` (no bottom bar, no radio bar, no medium rail) and expanded (`>= 840`) uses `AppNavigationRail` + `AppBreadcrumbs` (no FAB).
- **Files:** `lib/ui/app_mode.dart` *(new)*, `lib/widgets/common/mode_fab.dart`, `lib/views/main_navigation_view.dart`, `lib/widgets/common/app_navigation_rail.dart`, widget & state tests, `tool/widgetbook/stories/shell_stories.dart`
- **Acceptance criteria:**
  - Compact (`390`) and medium (`768`) render `ModeFab` with `80px` content bottom clearance and zero bottom nav bar or rail.
  - Expanded (`1280`) renders left rail (`240–256px`) with primary modes, *More* (`Activity`, `Catalog`), and Settings footer, and zero floating FAB.
  - Disabling all but 1 mode hides `ModeFab` and removes bottom clearance automatically.
  - Scrolling content down tucks `ModeFab` to a 48px icon peek; scroll-up, peek tap, or opening the switcher restores the full pill; list rows do not shift.
  - Settings Functionality `Show mode button` off hides `ModeFab` and its clearance; mode changes remain available from Settings, dashboard links, and the expanded rail.

---

## PR 4 — Adaptive Dashboard Variants (`A12`) & Concrete Item-Grounded Copy

- **Scope:** Update `DashboardView` and `lib/widgets/dashboard/*` to handle all 6 ADR 0008 module/data states (`full`, `partial-no-expiry`, `single-mode-inventory`, `all-off-readonly` / `My data`, `empty-first-run`, `empty-all-off`), dynamic insight-strip column count, and concrete item/date/count copy (zero generic filler or internal module IDs).
- **Files:** `lib/views/dashboard_view.dart`, `lib/widgets/dashboard/*.dart`, `lib/widgets/collection/account_kickstart_card.dart`, `assets/translations/{en,nb}.json`, `test/views/dashboard_view_test.dart`, `tool/widgetbook/stories/dashboard_stories.dart`
- **Acceptance criteria:**
  - Every one of the 6 `A12` presets renders cleanly in Widgetbook (`en`/`nb`, light/dark, compact/medium/expanded) matching [PAGES.md](PAGES.md#2-dashboard-variants-a12).
  - Zero-data first run hides insight tiles; all-off read-only surfaces stored items + delete + JSON export + Settings link.

---

## PR 5 — Mode Projections & List/Row Parity (`Shopping`, `Expiry`, `Inventory`, `Activity`)

- **Scope:** Align the 4 mode projections and shared row/query widgets (`ProductListItem`, `ShoppingListItemCard`, `ListQueryControls`, `SearchField`, `ActivityTile`) with `A11` headers, chips-above-search layout, 60px row rhythm, empty states, and 48px targets.
- **Files:** `lib/widgets/product/product_list_item.dart`, `lib/widgets/collection/shopping_list_item_card.dart`, `lib/widgets/inventory/list_query_controls.dart`, `lib/widgets/common/search_field.dart`, `lib/widgets/activity/activity_tile.dart`, mode view files, tests & `tool/widgetbook/stories/lists_stories.dart`
- **Acceptance criteria:**
  - Filter chips and sort selector always sit above the search box; zero redundant prefixes (e.g. no `Estimated:` on expiry chips).
  - Mode empty states preserve breadcrumbs and `ModeFab` with concrete copy.

---

## PR 6 — Personal (`inventory`) & Global (`catalog`) Product Detail Views (`C7`, `C9`)

- **Scope:** Align `ProductDetailView` / `ProductDetailsCard` / `ExpiriesSection` as the **Personal (`inventory`) product** (`C7`: private stock batches, expiry dates, location, `Mark 1 used` primary CTA, `Move location` / `Add to Shopping` / `Thrown away` with Undo, ADR 0008 read-only floor, and GTIN link to Global Catalog) and add the consumer **Global (`catalog`) product** detail view (`C9`: read-only shared GTIN facts, observed shelf life, household stock bridge, `+ Add to inventory` / `+ Shopping list` CTAs). Catalog kinds beyond products stay on #1029.
- **Files:** `lib/views/product_detail_view.dart`, `lib/views/catalog_product_detail_view.dart` *(new)*, `lib/widgets/product/product_details_card.dart`, `lib/widgets/product/expiries_section.dart`, `lib/app/routes.dart`, `assets/translations/{en,nb}.json`, unit/widget tests, `tool/widgetbook/stories/products_stories.dart`
- **Acceptance criteria:**
  - Personal product clearly shows household-private stock batches & history and links to the Global Catalog product when GTIN-matched.
  - Global Catalog product renders read-only shared facts with clear household stock status (`2 pc currently in Fridge` vs `Not currently tracked`) and bidirectional navigation.
  - Read-only `inventoryData` floor (`module_inventory` off) strips write controls while preserving batch viewing and delete.

---

## PR 7 — Single-Page Settings Consolidation (`F3`)

- **Scope:** Refactor `SettingsView` from the 11-entry split `SettingsHub` into a single fixed-width centered column (`maxWidth: 680–760px`) containing **Account** (with Sign out & Delete account), merged **Appearance** (Theme + Language segmented toggles), **Functionality**, **Data & connections**, and merged **About** (What's new, Terms, Privacy, Version). Keep external legal routes reachable.
- **Files:** `lib/views/settings_view.dart`, `lib/widgets/settings/appearance_section.dart`, `lib/widgets/settings/about_section.dart`, `lib/widgets/settings/settings_hub.dart` (retire if unused), `lib/app/routes.dart`, `test/views/settings_view_test.dart`, `tool/widgetbook/stories/settings_stories.dart`
- **Acceptance criteria:**
  - All controls fit in one calm scrollable column across compact, medium, and expanded.
  - Existing external legal routes (`/terms`, `/privacy`, `/changelog`) remain reachable.

---

## PR 8 — Open-Source Licenses (`F12`: About Row + `/settings/licenses` Reader)

- **Scope:** Add the `Open-source licenses` row inside **About** opening a dedicated `/settings/licenses` route backed lazily by `LicenseRegistry.licenses`, search + SPDX filter chips, full-page drill-down on compact/medium, and split master-detail (`68ch` verbatim notice + `Copy text`) on expanded (`>= 840`).
- **Files:** `lib/widgets/settings/about_section.dart`, `lib/views/open_source_licenses_view.dart`, `lib/widgets/settings/license_row.dart`, `lib/widgets/settings/license_text_viewer.dart`, `lib/app/routes.dart`, `assets/translations/{en,nb}.json`, `test/views/open_source_licenses_view_test.dart`, `tool/widgetbook/stories/settings_stories.dart`
- **Acceptance criteria:**
  - `LicenseRegistry.licenses` loads lazily only when `/settings/licenses` opens.
  - Search and filter chips narrow packages smoothly; expanded (`>= 840`) renders side-by-side list + verbatim notice.

---

## PR 9 — Mode Switcher Configuration in Settings (`F13` v1: Predefined Modes)

- **Scope:** Persist `ModeSwitcherPreferences` (enabled flags, order, FAB left/right edge, start mode `dashboard | lastUsed`, `showModeButton`) in user preferences; render the inline **Mode switcher** card inside single-page Settings (`Dashboard` pinned `Root`, drag grip on compact, inline 48px up/down arrows on medium/expanded, `Sole mode` minimum-1 invariant, ADR 0008 `Module off` row with `Enable` link) and a **Functionality** `Show mode button` switch; wire live updates into `ModeFab` and `AppNavigationRail`.
- **Files:** `lib/services/mode_switcher_preferences.dart`, `lib/widgets/settings/mode_switcher_section.dart`, `lib/widgets/settings/mode_config_row.dart`, `lib/views/settings_view.dart`, `lib/views/main_navigation_view.dart`, `assets/translations/{en,nb}.json`, tests & `tool/widgetbook/stories/settings_stories.dart`
- **Acceptance criteria:**
  - Reordering or toggling modes in Settings immediately updates both `ModeFab` (compact/medium) and `AppNavigationRail` (expanded).
  - Enforces `Dashboard` slot-1 root lock (`>= 2` modes) and `Sole mode` minimum-1 lock (`1` mode hides FAB).
  - Functionality `Show mode button` persists and immediately shows or hides `ModeFab`.

---

## PR 10 — State-Constrained Custom Modes (`F13` v2)

- **Scope:** Add `+ Add custom mode` (`AdaptiveSheet` bottom sheet / `560px` dialog) allowing users to configure up to **3** custom modes constrained strictly to state already present/available in the target module/view (`baseView: inventory | shopping | expiry`, location/store/window filter, sort, icon), persisted alongside `ModeSwitcherPreferences`, reorderable with predefined modes, editable, and removable with Undo.
- **Files:** `lib/services/mode_switcher_preferences.dart`, `lib/widgets/settings/custom_mode_sheet.dart`, `lib/widgets/settings/mode_switcher_section.dart`, `lib/views/main_navigation_view.dart`, `assets/translations/{en,nb}.json`, tests & Widgetbook stories
- **Acceptance criteria:**
  - Creating a custom mode (e.g. `Freezer stock` = `Inventory` filtered to `Freezer`) updates global `mode`, `ModeFab`, `AppNavigationRail`, and `AppBreadcrumbs` (`Dashboard › Freezer stock`).
  - Capped at 3 custom modes (max 7 switcher slots); deleting offers Undo.
  - **Future v3 note (separate follow-up epic):** Arbitrary user-composed & agent-generated multi-widget modes will build on the shared **Custom View / Screen** feature once that contract is specified.

---

## PR 11 — Widgetbook Parity Sign-Off & CI Smoke Gate

- **Scope:** Final side-by-side audit of every `WIDGET` vs `PAGE` across Light/Dark, `en`/`nb`, and `390`/`768`/`1280`; update `design/WIDGETS.md` status to `synced` and `specs/status.md` sync ledger; ensure `test/widgetbook/widgetbook_smoke_test.dart` runs in CI.
- **Files:** `design/WIDGETS.md`, `specs/status.md`, `test/widgetbook/widgetbook_smoke_test.dart`, `.github/workflows/` (if needed)
- **Acceptance criteria:**
  - Zero remaining `Gap vs PAGES` rows in `design/WIDGETS.md`.
  - `make check` and full Widgetbook smoke suite pass across all locales, themes, and breakpoints.
