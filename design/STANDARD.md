# Visual & UX Standard — Core Widgets

Canonical visual and interaction standard for FoodSavr's core UI layer (`lib/ui/`, `lib/widgets/`, `lib/views/`). Grounded in `lib/ui/app_theme.dart`, `lib/ui/adaptive_layout.dart`, `specs/user-stories.md` (#599, #803), and `specs/registries/feature-modules.yaml` (ADR 0008).

## 1. Tokens & Breakpoints

- **Color scheme:** Material 3 `ColorScheme.fromSeed(seedColor: Color(0xFF13C8EC))` (`AppTheme.brandColor`) with surface overrides (`#F6F8F8` light / `#101F22` dark) and high-contrast link/focus colors (`#085A73` light / `#67E2F7` dark). Status is never conveyed by color alone (pair with icon/label).
- **Typography:** Roboto (`AppTheme._buildTextTheme`); no custom display font.
- **Window sizes (`lib/constants/adaptive_layout.dart` -> `lib/ui/adaptive_layout.dart`):**
  - **Compact (`< 600`):** 16px horizontal padding, full-width column, 16px card radius, elevation 1 cards.
  - **Medium (`600–839`):** 24px horizontal padding, `maxContentWidth: 760`, 12px card radius, elevation 1 cards.
  - **Expanded (`>= 840`):** 32px horizontal padding, `maxContentWidth: 960` (`detailMaxWidth: 720`, `settingsWidth: 680`), 12px card radius, flat bordered cards (`elevation: 0`, `outlineVariant` border).
- **Hit targets & stability:** Every interactive control has a `>= 48px` tap target. Hover, focus, and press change color/elevation only—never shift, resize, or reflow elements (`specs/user-stories.md` rule 4).

## 2. Global `mode` Architecture & Adaptive Shell

### What a mode is (canonical spec)

- **Definition:** A **mode** is a combination of state in a module/widgets. One mode represents a future view an agent would be able to generate.
- **Global state (`mode`):** The app tracks a single global state `mode` that resolves which module/widget state projection renders inside the shell.
- **Evolution path:**
  1. **v1 (Predefined modes):** Built-in named combinations of module/widget state (`Dashboard`, `Shopping`, `Expiry`, `Inventory`, `Activity`, `Catalog`), gated by ADR 0008 feature modules.
  2. **v2 (State-constrained custom modes):** Users configure custom modes limited strictly to the state already present/available in the target module/view (filters, sort, grouping, active view flags).
  3. **v3 (Future — Composable Custom Views / Screens):** Users and agentic AI store their own combined widgets as a mode. **Both agentic AI views and custom widget-composed modes depend on the shared Custom View / Screen feature** (a declarative widget-composition contract).

### Adaptive shell breakpoints

One top-down, datamodel-driven shell replaces per-module navigation chrome:

| Window size | Primary navigation | Location cue | Excluded chrome |
| --- | --- | --- | --- |
| **Compact (`< 600`)** | Floating `ModeFab` (`80px` bottom clearance when shown) | Inline `AppBreadcrumbs` trail when nested (`Dashboard › <Mode>`) | No bottom bar, no rail, no segmented radio bar |
| **Medium (`600–839`)** | Floating `ModeFab` (`80px` bottom clearance when shown) | Full-width `AppBreadcrumbs` bar with `1px` bottom divider | No left rail (preserves full `760px` column), no segmented radio bar |
| **Expanded (`>= 840`)** | Persistent left mode rail (`240–256px`: primary modes, *More*, Settings) | Full-width `AppBreadcrumbs` bar with `1px` bottom divider | No floating `ModeFab` |

**Why no radio/tab bar:** A persistent radio bar duplicates mode state already communicated by active list content + `AppBreadcrumbs` and adds header noise.

## 3. Mode Switcher FAB (`ModeFab`)

- **Appearance:** Tonal extended FAB pill showing active mode icon, active mode label, and vertical swap indicator (`unfold_more`), docked to the user's preferred edge (default bottom-right; configurable to bottom-left in Settings per rule 2).
- **Popover menu:** Lists `Dashboard` (root) followed by enabled primary modes with live urgency/item counts, a divider, and secondary views (`More views`, e.g. `Activity`). Disabled ADR 0008 modules omit themselves automatically.
- **Collapse invariant:** When `<= 1` functional mode is active (single-mode `Inventory` or read-only `My data`), the FAB and its `80px` bottom clearance disappear completely.
- **Partial hide while reading:** When `ModeFab` is enabled, scrolling content down tucks the pill toward its docked edge until only a 48px icon peek remains. The peek keeps the active-mode icon and stays tappable. Scrolling up, tapping the peek, or opening the switcher restores the full pill. The tuck is overlay motion only: list rows do not shift, and the `80px` clearance stays while the FAB is enabled.
- **Permanent hide:** Settings **Functionality** has a `Show mode button` switch, default on. Turning it off hides `ModeFab` completely, including the peek, and removes the `80px` clearance. Mode changes then happen from the Settings **Mode switcher** card, from dashboard section links, and from the expanded rail. Turning the switch back on restores the FAB. Permanent hide is independent of the `<= 1` mode collapse.

## 4. Breadcrumbs (`AppBreadcrumbs`)

- Matches `lib/widgets/common/app_breadcrumbs.dart`: `minHeight: 40–44px`, link-colored ancestor segments with underline on hover/focus (`AppTheme.linkColorFor`), `chevron_right` separators, semi-bold current leaf.
- Full-width bar with `1px` bottom `outlineVariant` divider on **medium** and **expanded**; compact shows a lightweight inline trail when nested (`crumbs.length > 1`, keeping compact paths to `<= 3` segments so they stay single-line at `390px`).
- Root and nested paths:
  - `Dashboard` -> `Dashboard › Shopping`, `Dashboard › Expiry`, `Dashboard › Inventory`, `Dashboard › Activity`
  - Single-mode root: `Inventory` | All-off read-only root: `My data`
  - Settings: `Dashboard › Settings`, `Dashboard › Settings › Open-source licenses` (`› <package>`), `Dashboard › Settings › Mode switcher`

## 5. Lists, Search & Rows

- **Search & filter (`SearchFilter` / `ListQueryControls`):** Filter chips with counts and sort picker sit **above** the search field so badges never collide (`specs/user-stories.md:54`).
- **Row anatomy (`ProductListItem`, `ShoppingListItemCard`, `ActivityTile`, `LicenseRow`, `ModeConfigRow`):**
  - `>= 56–60px` row height with `1px` `outlineVariant` dividers inside cards (`Section` + `List`).
  - No redundant prefixes (e.g. expiry chips show `Today`, `Tomorrow`, `2 days`, `Expired`—never `Estimated:` per rule 12).
  - Actions dock to the trailing edge (or leading when user action-edge preference requests it).

## 6. Dashboard Cards & Adaptive Variants (ADR 0008)

- **Concrete copy everywhere:** Headers, subtitles, stat tiles, and empty kickstarters cite actual items, dates, stores, and counts (e.g. `Kyllingfilet expired · Lettmelk today · 3 to buy`). Never display generic filler or internal module IDs (`inventoryData`, `dataPortability`).
- **Dynamic insight strip (`DashboardInsightsSection`):** Shown only when `basicInsights` is enabled **and** items exist; renders tiles only for enabled sibling modules (`Expiring`/`Expired` -> `expiryTracking`, `Tracked` -> `inventoryData`, `To buy` -> `shoppingLists`, `Receipts` -> `receiptScan`), adapting column count to match visible tiles.
- **Zero-data first run:** Hides insight tiles so kickstarter actions never repeat, suppresses zero badges, and omits kickstarter cards for disabled modules.
- **All-off read-only floor:** Even when `module_inventory` is kill-switched or every user-hideable module is off, `My data` surfaces read-only stored items (delete still allowed), a Settings link banner, and `Export stored data (JSON)` / `Delete account data`.

## 7. Settings Sections (Compact Single-Page)

Single fixed-width centered column (`maxWidth: 680–760px`), replacing the 11-entry split `SettingsHub`:

1. **Account** — Profile summary, `Sign out`, and `Delete account` (kept with account actions, never under About per `specs/user-stories.md:85`).
2. **Appearance** *(merged Language + Theme)* — Shorthand segmented toggles for `Theme` (`System | Light | Dark`) and `Language` (`English | Norsk`).
3. **Mode switcher** *(inline card)* — `Dashboard` pinned as `Root` when `>= 2` modes are active; toggleable & orderable predefined modes (`drag_indicator` on compact, inline `48px` up/down arrows on medium/expanded); `Sole mode` minimum-1 lock; `Module off` muted state with `Enable` link; `Floating button side` (`Left | Right`); `Start app on` (`Dashboard | Last used`); optional v2 `+ Add custom mode` (up to 3 saved datamodel filter presets).
4. **Functionality** — Feature module visibility, camera access, and `Show mode button` (permanent `ModeFab` hide).
5. **Data & connections** — Import/export JSON and social/store sign-in providers.
6. **About** *(merged Changelog + Legal + About)* — `What's new`, `Terms of service`, `Privacy policy`, **`Open-source licenses`** (`42 packages · BSD-3-Clause, MIT, Apache-2.0`), and `App version`.
   - **Open-source licenses (`/settings/licenses`):** Option A — dedicated searchable route backed lazily by `LicenseRegistry.licenses` with SPDX filter chips, full-page drill-down on compact/medium, and split master-detail (`68ch` verbatim notice + `Copy text`) on expanded (`>= 840`).

## 8. Personal (`inventory`) & Global (`catalog`) Products (`C7`, `C9`)

FoodSavr strictly separates **private household stock** from **shared canonical definitions**:

- **Personal (`inventory`) product (`C7`):**
  - Breadcrumb: `Dashboard › Inventory › <Product>` (`Inventory › <Product>` on compact; `My data › <Product>` when read-only).
  - Shows household-owned stock batches (`InventoryEntry`) with individual expiry dates, storage location (`Fridge`, `Freezer`, `Pantry`), quick actions (`Mark 1 used`, `+ Add expiry`, `Move location`, `Add to Shopping`, `Thrown away` with Undo), personal purchase/shelf-life history, and a bridge card linking to the shared Global Catalog entry when GTIN-linked.
  - Under the ADR 0008 `inventoryData` read-only floor (`module_inventory` off), write actions drop out while stored batches, delete, and Settings access remain available.
- **Global (`catalog`) product (`C9`):**
  - Breadcrumb: `Dashboard › Catalog › <Product>` (`Catalog › <Product>` on compact); highlights `Catalog` under *More* in the left rail / FAB.
  - Shows read-only shared GTIN facts (barcode, brand, packaging, category, default storage, observed shelf life), a household bridge card (`2 pc currently in Fridge -> Open personal product` when owned, or status note when not owned), and primary header CTAs (`+ Add to inventory`, `+ Shopping list`).
- **Catalog scope:** This pack covers shared **Products**. Further catalog kinds stay on [#1029](https://github.com/JoachimTislov/foodsavr/issues/1029).
