# Widgetbook Setup Plan

Architecture for a `widgetbook` catalog that renders **live `WIDGETS` (`lib/widgets/...`) side-by-side with target `PAGES` (`design/renders/...`)** so every PR can be visually verified across themes, locales, breakpoints, and ADR 0008 module combinations.

> **Status:** PR 1 landed. Widgetbook lives in `tool/widgetbook/` and is hosted at `/widgetbook/` on channel sites. Remaining stories land with PR 2–PR 11.

## 1. Package & Entrypoint Layout

Keep Widgetbook completely out of release bundles while sharing root assets (`assets/translations/`, `design/renders/`) with zero duplication:

- **Dependency (`pubspec.yaml` -> `dev_dependencies`):**
  - `widgetbook: ^3.10.0` (manual use-case tree first; optional `widgetbook_annotation` + `widgetbook_generator` only if the catalog grows past ~40 entries so `build_runner` stays fast).
- **Entrypoint:** `tool/widgetbook/main.dart` (launched via `flutter run -t tool/widgetbook/main.dart -d chrome` or `make widgetbook`).
- **Release safety:** Release builds target `lib/main.dart` only; `tool/widgetbook/` and `dev_dependencies` are never compiled into Android/iOS/web production builds.
- **Asset mounting:** Register `design/renders/` only in a dev/widgetbook asset check or load via `AssetImage` when running Widgetbook (in PR 1, verify `flutter build web` tree-shakes unused debug assets or place target PNG manifest behind a `tool/widgetbook/pubspec.yaml` wrapper if bundle-size CI flags them).

```text
tool/widgetbook/
  main.dart                    # EasyLocalization + Widgetbook.material(...) root
  addons/
    adaptive_viewport_addon.dart   # compact (390), medium (768), expanded (1280)
    app_theme_addon.dart           # AppTheme.themeFor(brightness, windowSize)
    app_mode_knob.dart             # Global `mode` state selector (v1 predefined + v2 custom presets)
    feature_module_knob.dart       # ADR 0008 FeatureModuleScope live toggles
  frames/
    design_comparison_frame.dart   # Side-by-side | Live only | Target PNG overlay
  fixtures/
    kitchen_fixtures.dart          # Mirrors design/src/fixtures/kitchen.mjs (no Firebase)
  stories/
    shell_stories.dart             # MainNavigationView / AdaptiveShell / ModeFab / AppBreadcrumbs
    dashboard_stories.dart         # DashboardView / Insights / Kickstarters (6 ADR 0008 states)
    lists_stories.dart             # ProductListItem / ShoppingListItemCard / SearchFilter / ActivityTile
    products_stories.dart          # Personal (inventory) product (C7) & Global (catalog) product (C9)
    settings_stories.dart          # SettingsView / Appearance / About / Licenses / ModeSwitcher
```

## 2. Core Addons & Knobs

Every Widgetbook story automatically inherits four global controls:

1. **Theme (`AppTheme` from `lib/ui/app_theme.dart`):**
   - `Light` -> `AppTheme.themeFor(Brightness.light, activeWindowSize)`
   - `Dark` -> `AppTheme.themeFor(Brightness.dark, activeWindowSize)`
   - Dynamically re-evaluates `AdaptiveLayout.tokensFor(activeWindowSize)` whenever the viewport addon changes, matching real app runtime behavior.
2. **Locale (`easy_localization` + `assets/translations/`):**
   - `en` (`assets/translations/en.json`)
   - `nb` (`assets/translations/nb.json`) — catches long Norwegian label wrapping and alignment issues (`specs/user-stories.md:107`).
3. **Screen Size (`AdaptiveLayout` from `lib/constants/adaptive_layout.dart`):**
   - `Compact` (`390 × 844`, `WindowSize.compact`)
   - `Compact narrow` (`320 × 568`, stress-test edge case)
   - `Medium` (`768 × 1024`, `WindowSize.medium`, `600–839`)
   - `Expanded` (`1280 × 800`, `WindowSize.expanded`, `>= 840`)
   - Wraps the child in an explicit `MediaQuery` override with the selected `Size` so `WindowSize.of(context)` and `AdaptiveLayout.tokensOf(context)` resolve identically to real devices.
4. **Global `mode` & ADR 0008 Feature Module Knobs (`AppMode` + `FeatureModuleScope`):**
   - Active global `mode` selector (`Dashboard`, `Shopping`, `Expiry`, `Inventory`, `Activity`, `Catalog`, plus v2 state-constrained custom mode presets like `Freezer stock`).
   - ADR 0008 preset knob (`Full`, `Partial — no expiry/receipt`, `Single mode — inventory only`, `All switchable off — read-only`, `Empty first run`, `Empty all off`) plus per-module boolean overrides (`shoppingLists`, `expiryTracking`, `activity`, `receiptScan`, `basicInsights`, `autoShoppingList`).

## 3. Side-by-Side Comparison Frame (`DesignComparisonFrame`)

Every story declares its target render path from `design/renders/pages/...` (auto-selecting `screen.png`, `screen_medium.png`, `screen_medium_dark.png`, or `screen_expanded.png` based on active theme + viewport):

- **Mode knob:** `Side-by-side` (default on wide host browsers) | `Live widget only` | `Target design only` | `Diff overlay (50% opacity)`.
- **Labels:** Explicitly badges the left pane **`WIDGET (Current: lib/...)`** and the right pane **`PAGE (Target: design/...)`** so reviewers and cheap implementation models can spot spacing, radius, copy, and hierarchy drift immediately.

## 4. Zero-Backend Isolation

- Stories never call `Firebase.initializeApp()`, `CloudFirestore`, or real `GetIt` singletons.
- Widgetbook provides pure in-memory fakes/fixtures (`KitchenFixtures`) mirroring `design/src/fixtures/kitchen.mjs` (same Norwegian grocery items, Mon 30 Nov 2026 anchor date, 24 tracked items, 42 `pubspec.yaml` packages).
- Where a current `lib/views/` widget reads `watchIt<Controller>()`, PR 1 introduces thin constructor-injection or test-fake overrides only where needed (zero production behavior change).

## 5. Verification, Map Sync & CI Integration

- **Local developer loop:** `make widgetbook` runs `flutter run -t tool/widgetbook/main.dart -d chrome`.
- **Shared manifest (`design/map.json`) → Live map sync (`make map-sync`):**
  - Every Widgetbook story registers under the matching `(pageId, stateId)` key from `design/map.json` (e.g. `dashboard/full`, `personal-product/in-stock`).
  - A headless Flutter capture test (`test/widgetbook/capture_map_renders_test.dart`) renders every registered story at `compact (390)`, `medium (768)`, and `expanded (1280)` × `light`/`dark` into `design/renders/live/<pageId>/<stateId>/screen*.png`.
  - Running `node design/src/build.mjs --no-render` automatically discovers `design/renders/live/**` and enables the **`Target | Live | Compare`** toggle inside `design/map.html`.
  - Running `node design/src/tools/check-map.mjs` verifies manifest integrity, PNG existence, and `map.html` freshness.
- **Headless smoke test (`test/widgetbook/widgetbook_smoke_test.dart`):** Pumps every registered Widgetbook use case at `compact (390)`, `medium (768)`, and `expanded (1280)` in `en` and `nb` to assert zero layout overflows (`RenderFlex overflowed`) and zero uncaught exceptions in `make check`.
