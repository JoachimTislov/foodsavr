# WIDGETS — Current-State App Components (`lib/`)

**`WIDGETS` = the real Flutter components currently shipped in `lib/widgets/` and `lib/views/` today.** Each row maps a live widget to its gap against [PAGES.md](PAGES.md) and the PR in [PR_PLAN.md](PR_PLAN.md) that closes the gap.

## 1. Shell, Navigation & Breadcrumbs

| Current widget / view | Path | Current behavior | Gap vs `PAGES` (`A11`) | Target PR |
| --- | --- | --- | --- | --- |
| `MainNavigationView` | `lib/views/main_navigation_view.dart` | `NavigationBar` on compact; `AppNavigationRail` starting at **medium** (`>= 600`) | Replace compact bottom bar & medium rail with `ModeFab`; start rail at **expanded** (`>= 840`); auto-collapse when `<= 1` mode | PR 3 |
| `AppNavigationRail` | `lib/widgets/common/app_navigation_rail.dart` | Fixed rail items + `SettingsTaskBar` bottom controls | Support dynamic ordered mode list, count badges, *More* divider, and clean Settings footer without duplicate theme/language task bar | PR 3 |
| `AppBreadcrumbs` | `lib/widgets/common/app_breadcrumbs.dart` | Full-width bar on medium/expanded when `crumbs.length > 1`; hidden on compact | Support root mode path (`Dashboard`, `Inventory`, `My data`), compact inline trail when nested, and segment keys for `licenses` & `mode-switcher` | PR 2 |
| `ModeFab` *(missing)* | `lib/widgets/common/mode_fab.dart` *(new)* | Does not exist yet | New floating extended FAB + popover (`Dashboard`, active modes with counts, *More views*, left/right edge pref, `<= 1` collapse) | PR 3 |

## 2. Dashboard Cards & Adaptive Variants

| Current widget / view | Path | Current behavior | Gap vs `PAGES` (`A12`) | Target PR |
| --- | --- | --- | --- | --- |
| `DashboardView` | `lib/views/dashboard_view.dart` | Multi-section view with `DashboardSectionGrid` and static date subtitle | Replace generic copy with concrete item/count summary; support all 6 ADR 0008 states (`single-mode-inventory`, `all-off-readonly` / `My data`, `empty-all-off`) | PR 4 |
| `DashboardInsightsSection` / `InsightTile` | `lib/widgets/dashboard/dashboard_insights_section.dart`, `insight_tile.dart` | Fixed stat tiles | Dynamic column count matching enabled sibling modules; hide strip on zero-data first run; concrete item/store hints | PR 4 |
| `ExpiringSoonSection` / `ExpiredItemsSection` | `lib/widgets/dashboard/expiring_soon_section.dart`, `expired_items_section.dart` | Separate expiry blocks | Unified `Use first` preview on Dashboard linking to `Dashboard › Expiry` (`Open Expiry`) | PR 4 |
| `DashboardCollectionsSection` | `lib/widgets/dashboard/dashboard_collections_section.dart` | Collection cards | Mode-gated `To buy` (with `Suggested` banner when `autoShoppingList` is on) and `Inventory` preview cards | PR 4 |
| `AccountKickstartCard` / `KickstartCard` | `lib/widgets/collection/account_kickstart_card.dart`, `common/kickstart_card.dart` | Static first-run prompts | Module-gated concrete kickstarters (`Scan a receipt`, `Pick everyday staples`, `Add one product`, `Paste a shopping list`) without repeating insight CTAs | PR 4 |

## 3. Lists, Search & Mode Projections

| Current widget | Path | Current behavior | Gap vs `PAGES` (`A11`) | Target PR |
| --- | --- | --- | --- | --- |
| `ProductListItem` / `ProductCardCompact` | `lib/widgets/product/product_list_item.dart`, `product_card_compact.dart` | Varied heights and trailing controls | Standardize 60px row anatomy, expiry & location chips, inline `+ Add expiry` affordance (gated by `expiryTracking`), 48px targets | PR 5 |
| `ShoppingListItemCard` | `lib/widgets/collection/shopping_list_item_card.dart` | Per-list card layout | Unified `To buy` + `Suggested` reason rows inside `Dashboard › Shopping` with store filter chips | PR 5 |
| `ListQueryControls` / `SearchField` / `ListSortMenu` | `lib/widgets/inventory/list_query_controls.dart`, `common/search_field.dart`, `inventory/list_sort_menu.dart` | Separate search and chip layouts per screen | Consistent `SearchFilter` order (chips + sort above search field, 52px input height, `outlineVariant` border) | PR 5 |
| `ActivityTile` | `lib/widgets/activity/activity_tile.dart` | Standalone history tile | Consistent 64px action row inside `Dashboard › Activity` with inline revert metadata | PR 5 |
| `AdaptiveSheet` | `lib/widgets/common/adaptive_sheet.dart` | Bottom sheet on compact, dialog on wide | Verify `560px` max dialog width, single close button (`specs/user-stories.md:86`), reuse for `Add custom mode` | PR 5 / PR 9 |

## 4. Personal (`inventory`) & Global (`catalog`) Products

| Current widget / view | Path | Current behavior | Gap vs `PAGES` (`C7`, `C9`) | Target PR |
| --- | --- | --- | --- | --- |
| `ProductDetailView` / `ProductDetailsCard` | `lib/views/product_detail_view.dart`, `lib/widgets/product/product_details_card.dart` | Single product card mixing stock summary and expiry dates | Separate personal stock batches, personal purchase/shelf-life history, read-only `inventoryData` floor, and explicit link to the Global Catalog entry (`C7`) | PR 6 |
| `ExpiriesSection` / `StockActions` | `lib/widgets/product/expiries_section.dart`, `stock_actions.dart` | Inline batch list and separate action buttons | Unified batch rows with expiry chips, `Mark 1 used` primary header CTA, `Move location` / `Add to Shopping` / `Thrown away` with Undo (`C7`) | PR 6 |
| `ProductLookupPanel` / `CatalogReviewQueueView` *(no consumer catalog detail)* | `lib/widgets/product/product_lookup_panel.dart`, `lib/views/catalog_review_queue_view.dart` | Lookup panel for adding items + admin review queue; no user-facing Global Catalog product detail view | Add consumer **Global Catalog product detail** (`C9`) showing shared read-only GTIN facts, observed shelf life, household stock bridge, and `+ Add to inventory` / `+ Shopping list` CTAs (extensible for future Meals, Recipes, Meal plans) | PR 6 |

## 5. Settings, Licenses & Mode Switcher Configuration

| Current widget / view | Path | Current behavior | Gap vs `PAGES` (`F3`, `F12`, `F13`) | Target PR |
| --- | --- | --- | --- | --- |
| `SettingsView` / `SettingsHub` / `SettingsSectionId` | `lib/views/settings_view.dart`, `lib/widgets/settings/settings_hub.dart`, `settings_section_id.dart` | 11-entry master-detail hub splitting Language/Theme and Changelog/Legal/About | Consolidate into single-page centered column (`Account`, merged `Appearance`, inline `Mode switcher`, `Functionality`, `Data & connections`, merged `About`) | PR 7 |
| `AppearanceSection` / `ShorthandToggles` | `lib/widgets/settings/appearance_section.dart`, `shorthand_toggles.dart` | Split into separate `language` and `theme` hub entries | Render unified **Appearance** card with `Theme` (`System | Light | Dark`) and `Language` (`English | Norsk`) segmented pills | PR 7 |
| `AboutSection` | `lib/widgets/settings/about_section.dart` | Split across `changelog`, `legal`, and `about` hub entries; no licenses row | Render unified **About** card (`What's new`, `Terms of service`, `Privacy policy`, `Open-source licenses`, `App version`) | PR 7 / PR 8 |
| `OpenSourceLicensesView` / `LicenseRow` / `LicenseText` *(missing)* | `lib/views/open_source_licenses_view.dart`, `lib/widgets/settings/license_*.dart` *(new)* | Does not exist yet | Dedicated `/settings/licenses` route backed lazily by `LicenseRegistry.licenses`, SPDX filter chips, expanded split master-detail | PR 8 |
| `ModeSwitcherSection` / `ModeConfigRow` *(missing)* | `lib/widgets/settings/mode_switcher_section.dart`, `mode_config_row.dart` *(new)* | Does not exist yet | Inline Settings card for global `mode` config: predefined enable/disable, drag + arrow reorder, `Root` & `Sole mode` locks, `Module off` link, FAB edge, start mode (v1) + state-constrained custom modes (v2) | PR 9 / PR 10 |
