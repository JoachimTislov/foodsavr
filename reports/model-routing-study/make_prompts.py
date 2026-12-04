#!/usr/bin/env python3
"""Generate clean GitHub-style issue prompts (precise, terse, cold) for all 8 validated tasks."""

import json, os

OUT = "/home/joachim/projects/foodsavr/default/reports/model-routing-study/tasks_prompts.json"

PROMPTS = {
    "T1_ui_expanded": {
        "hints": ["lib/views/dashboard_view.dart"],
        "precise": """### Issue: Expanded dashboard layout clips or overflows at 2x text scaling

**Context**
On expanded desktop/tablet widths (e.g. 840 dp+) when system text scaling is set to 2.0x, the dashboard overview cards have fixed height constraints and the expanded header row overflows or hides action buttons.

**Relevant area**
`lib/views/dashboard_view.dart` (and inspect any child widgets it uses such as `DashboardActionChip` / overview cards before changing parent containers).

**Acceptance Criteria**
1. On expanded layouts (`>= 840 dp`) with 2x text scaling, overview cards grow vertically to fit their enlarged text without fixed height clipping or `RenderFlex` overflow.
2. The expanded header wraps title and action controls cleanly when they exceed available width so both header actions remain visible and tappable with zero overflow.
3. Do NOT place `Expanded` / `Flexible` widgets directly inside a `Wrap` (check child widget trees to avoid `ParentDataWidget` runtime exceptions).
4. Existing compact/medium/expanded dashboard tests continue to pass without regression.
5. Add or update widget test(s) under `test/` verifying expanded layout behavior at 840 dp and 2x text scale.""",
        "terse": """### Issue: Dashboard breaks on wide screens with large text

When text scale is set to 2x on desktop/expanded dashboard layouts, overview cards clip/overflow and the header actions get cut off or cause layout errors. Please fix the expanded dashboard layout and add tests so we can verify it cleanly.""",
        "cold": """### Issue: Expanded dashboard layout clips or overflows at 2x text scaling

**Acceptance Criteria**
1. On expanded layouts (`>= 840 dp`) with 2x text scaling, overview cards grow vertically to fit their enlarged text without fixed height clipping or `RenderFlex` overflow.
2. The expanded header wraps title and action controls cleanly when they exceed available width so both header actions remain visible and tappable with zero overflow.
3. Avoid `ParentDataWidget` runtime exceptions (do not put `Expanded`/`Flexible` inside a `Wrap`).
4. Existing dashboard tests continue to pass without regression.
5. Add or update widget test(s) under `test/` verifying expanded layout behavior at 840 dp and 2x text scale.""",
    },

    "T2_ui_a11y": {
        "hints": [
            "assets/translations/en.json",
            "assets/translations/nb.json",
            "lib/views/product_detail_view.dart",
            "lib/views/product_list_view.dart",
            "lib/views/profile_view.dart",
            "lib/views/select_products_view.dart",
            "lib/views/settings_view.dart",
            "lib/views/collection_detail_view.dart",
            "lib/widgets/auth/email_password_form.dart",
            "lib/widgets/product/product_form_dialog.dart",
            "lib/widgets/product/expiry_entries_editor.dart",
        ],
        "precise": """### Issue: Label icon-only controls and meet Flutter accessibility guidelines across core screens

**Context**
Core screens (`DashboardView`, `ProductDetailView`, `ProductFormView`, `SettingsView`, and related views/widgets) fail Flutter's `labeledTapTargetGuideline`, `androidTapTargetGuideline`/`iOSTapTargetGuideline`, and `textContrastGuideline` checks in light and dark themes because icon-only `IconButton`s lack tooltips and destructive profile colors hardcode low-contrast reds instead of `Theme.of(context).colorScheme.error`.

**Relevant area**
`lib/views/` (`product_detail_view.dart`, `product_list_view.dart`, `profile_view.dart`, `select_products_view.dart`, `settings_view.dart`, `collection_detail_view.dart`), `lib/widgets/` (`auth/email_password_form.dart`, `product/product_form_dialog.dart`, `product/expiry_entries_editor.dart`, etc.), and `assets/translations/en.json` + `nb.json`.

**Acceptance Criteria**
1. Every icon-only `IconButton` across `lib/views/` and `lib/widgets/` (especially on `DashboardView`, `ProductDetailView`, `ProductFormView`, `SettingsView`, `ProfileView`, `CollectionDetailView`, `ProductListView`, `SelectProductsView`, and auth/product forms) has a localized `tooltip` under the `a11y.*` translation namespace (in both `en.json` and `nb.json`).
2. Specifically include these exact English tooltips (with matching Norwegian Bokmal translations in `nb.json`):
   - `a11y.deleteProduct`: `"Delete product"` (used on `ProductDetailView`'s delete action)
   - `a11y.editProduct`: `"Edit product"`
   - `a11y.increaseQuantity`: `"Increase quantity"` (used on `ProductFormView`/quantity controls)
   - `a11y.decreaseQuantity`: `"Decrease quantity"`
   - `a11y.editCollection` / `a11y.deleteCollection`, `a11y.increaseDays` / `a11y.decreaseDays`, `a11y.showPassword` / `a11y.hidePassword`.
3. Destructive colors on `ProfileView` use `Theme.of(context).colorScheme.error` (not hardcoded low-contrast colors) so both light and dark themes pass `textContrastGuideline`.
4. All four core screens (`DashboardView`, `ProductDetailView`, `ProductFormView`, `SettingsView`) pass `androidTapTargetGuideline`, `iOSTapTargetGuideline`, `labeledTapTargetGuideline`, and `textContrastGuideline` in both `AppTheme.lightTheme` and `AppTheme.darkTheme`.
5. Add or update accessibility guideline test(s) under `test/` covering these screens.""",
        "terse": """### Issue: Accessibility guideline failures across core screens

Several icon-only buttons across views and widgets are missing localized tooltips, and destructive colors in the profile screen fail contrast checks in light/dark themes. Fix icon-only button labels and contrast so core screens (dashboard, product detail, product form, settings) pass Flutter's accessibility guidelines, and add tests.""",
        "cold": """### Issue: Label icon-only controls and meet Flutter accessibility guidelines across core screens

**Acceptance Criteria**
1. Every icon-only `IconButton` across `lib/views/` and `lib/widgets/` has a localized `tooltip` under `a11y.*` in both `assets/translations/en.json` and `nb.json`, including `"Delete product"` on product detail and `"Increase quantity"` / `"Decrease quantity"` on product form.
2. Destructive colors on the profile screen use `Theme.of(context).colorScheme.error` so both light and dark themes pass `textContrastGuideline`.
3. `DashboardView`, `ProductDetailView`, `ProductFormView`, and `SettingsView` pass `androidTapTargetGuideline`, `iOSTapTargetGuideline`, `labeledTapTargetGuideline`, and `textContrastGuideline` in light and dark themes.
4. Add or update accessibility test(s) under `test/` verifying the fix.""",
    },

    "T3_perf_coalesce": {
        "hints": [
            "lib/services/product_service.dart",
            "lib/widgets/dashboard/expiring_item_card.dart",
        ],
        "precise": """### Issue: Coalesce concurrent product fetches on cold dashboard load and flag stale upcoming items

**Context**
On a cold dashboard load, `getExpired` and `getExpiringSoon` concurrently call `getProducts(userId)` before the cache populates, triggering duplicate Firestore reads. Separately, if an item in the Upcoming (`ExpiringSoonSection`) list has entries that expired since the list was fetched (e.g. across midnight), `ExpiringItemCard` falls back to showing `"fresh"` instead of its expired status.

**Relevant area**
`lib/services/product_service.dart`, `lib/widgets/dashboard/expiring_item_card.dart`.

**Acceptance Criteria**
1. Concurrent calls to `ProductService.getProducts(userId)` (including via `getExpired` / `getExpiringSoon`) share a single in-flight repository query per user so a cold dashboard load reads products from the repository once instead of twice.
2. Once the in-flight query completes or errors, the in-flight tracker is cleaned up (and cache invalidation/clear resets cleanly so stale in-flight results do not poison subsequent reads).
3. In `ExpiringItemCard`, when a product's nearest/only expiry entries have already expired (days remaining `< 0`), display the relative expired status label using the existing expired formatter (e.g. `"Expired 1 day ago"` for `-1` day), NOT `"Fresh"` or a generic static string.
4. Add or update unit/widget tests under `test/` verifying both concurrent fetch deduplication (single repository call) and stale upcoming card display.""",
        "terse": """### Issue: Cold dashboard reads products twice and shows stale upcoming items as fresh

When the dashboard loads cold, concurrent `getProducts` calls trigger duplicate repository reads. Also, if an upcoming card's items expired since loading, the card displays "fresh" instead of expired. Fix both issues and add tests.""",
        "cold": """### Issue: Coalesce concurrent product fetches on cold dashboard load and flag stale upcoming items

**Acceptance Criteria**
1. Concurrent calls to `ProductService.getProducts(userId)` (including via `getExpired` / `getExpiringSoon`) share a single in-flight repository query per user so a cold dashboard load reads products from the repository once instead of twice.
2. In-flight state is cleaned up on completion/error and respects cache invalidation.
3. In `ExpiringItemCard`, an upcoming item whose entries are already expired (`< 0` days) renders the relative expired label (e.g. `"Expired 1 day ago"` for `-1` day) rather than `"Fresh"`.
4. Add or update unit/widget tests under `test/` covering both behaviors.""",
    },

    "T4_perf_rebuild": {
        "hints": [
            "lib/views/dashboard_view.dart",
            "lib/widgets/dashboard/dashboard_entry_points.dart",
        ],
        "precise": """### Issue: Stop recreating factory-registered OAuthController on every DashboardView rebuild

**Context**
`OAuthController` is registered as a factory in `getIt`. Because `DashboardView.build()` calls `getIt<OAuthController>()` directly and passes the instance to `DashboardEntryPoints`, every rebuild of `DashboardView` creates a brand-new, unloaded `OAuthController` instance, wasting work and hiding the `Integrations` quick action after rebuilds.

**Relevant area**
`lib/views/dashboard_view.dart`, `lib/widgets/dashboard/dashboard_entry_points.dart` (and update any existing widget test calling `DashboardEntryPoints` if its constructor changes).

**Acceptance Criteria**
1. Mounting `DashboardView` with `OAuthController` registered as a factory in `getIt` must invoke the `OAuthController` factory **only once** across multiple parent rebuilds of `DashboardView`.
2. Loaded OAuth connections are preserved across rebuilds so the `Integrations` action stays visible whenever connections exist.
3. `DashboardEntryPoints` keeps one controller instance for the lifetime of its state (e.g. accepting a factory callback like `OAuthController? Function() newIntegrations` or retaining one instance per state) and `dart analyze lib` plus existing tests pass cleanly.
4. Add or update widget test(s) verifying `OAuthController` is created only once across rebuilds and `Integrations` stays visible.""",
        "terse": """### Issue: DashboardView recreates OAuthController on every rebuild and hides Integrations

Because `OAuthController` is a factory in `getIt`, rebuilding `DashboardView` creates a new unloaded controller every time, breaking the Integrations button. Ensure only one `OAuthController` is created per dashboard state across rebuilds and add a test.""",
        "cold": """### Issue: Stop recreating factory-registered OAuthController on every DashboardView rebuild

**Acceptance Criteria**
1. Mounting `DashboardView` with `OAuthController` registered as a factory in `getIt` invokes the `OAuthController` factory only once across multiple parent rebuilds.
2. Loaded OAuth connections persist across rebuilds so the `Integrations` action remains visible.
3. Ensure `dart analyze lib` and existing tests remain green.
4. Add or update widget test(s) verifying single creation across rebuilds.""",
    },

    "T5_flow_recovery": {
        "hints": [
            "assets/translations/en.json",
            "assets/translations/nb.json",
            "lib/views/collection_detail_view.dart",
            "lib/views/receipt_scan_view.dart",
            "lib/widgets/collection/shopping_list_item_card.dart",
        ],
        "precise": """### Issue: Recover cleanly from partial failures in shopping list item actions

**Context**
Several multi-step shopping list actions leave partial or silent broken states when a step fails or a referenced product was deleted:
1. Duplicating a product creates the copy first and then adds it to the destination collection; if adding fails, the newly created copy is left orphaned in the repository and no error is shown.
2. Re-adding an item from purchase history whose underlying product was deleted fails instead of offering to recreate the product and add it to the shopping list.
3. Receipt scanning skips recording purchase history if the scanner view was closed before the async save finished.
4. Failing quick delete actions (from either the popup menu or long-press menu) are not surfaced to the user, or leave the item stuck disabled.

**Relevant area**
`lib/views/collection_detail_view.dart`, `lib/views/receipt_scan_view.dart`, `lib/widgets/collection/shopping_list_item_card.dart`, `assets/translations/en.json`, `assets/translations/nb.json`.

**Acceptance Criteria**
1. **Failed duplicate cleanup:** If creating a duplicate product succeeds but adding it to the destination collection throws, delete the newly created copy so no stray product remains, and show a localized error snackbar containing `"Could not duplicate"` (key `collection.duplicateError`: `"Could not duplicate the product. Try again."`, with Norwegian Bokmal translation in `nb.json`).
2. **Recreate deleted product from history:** When tapping `Re-add` on a purchase history entry whose product no longer exists, show a confirmation dialog (`collection.recreateTitle`: `"Product no longer exists"`, `collection.recreateMessage`: `"Create {name} again with quantity {quantity}?"`, with matching `nb.json` keys and a `Create` action). Only after confirming `Create`, create the product with that name and quantity and add it to the current shopping list (deleting the created product if adding to the collection fails).
3. **Receipt purchase history:** Record receipt purchases in purchase history even if the scanner widget was already unmounted/closed before the save completes.
4. **Failed quick delete reporting:** If deleting a product via either the popup menu or the long-press menu throws, surface the error message (`common.genericError` -> `"Something went wrong"`) and clear the pending state so the item's checkbox (`onChanged`) is re-enabled.
5. Add or update widget test(s) under `test/` verifying these recovery behaviors.""",
        "terse": """### Issue: Shopping list actions leave orphaned copies or fail silently on errors

Fix four recovery bugs in shopping list actions: (1) a failed duplicate leaves an orphaned product copy behind, (2) re-adding a deleted product from purchase history should prompt to recreate it, (3) receipt purchases should still be recorded even if the scanner closed, and (4) failed deletes from popup or long-press menus should show an error and re-enable the item. Add tests.""",
        "cold": """### Issue: Recover cleanly from partial failures in shopping list item actions

**Acceptance Criteria**
1. If duplicating a product fails when adding to the destination collection, delete the stray copy and show a localized error containing `"Could not duplicate"` (`collection.duplicateError`, en + nb).
2. Tapping `Re-add` on a purchase history entry whose product was deleted opens a confirmation dialog (`"Create {name} again with quantity {quantity}?"`, `collection.recreateTitle` / `collection.recreateMessage`, en + nb) with a `Create` button; confirming creates the product with that name and quantity and adds it to the list.
3. Receipt purchases are recorded in purchase history even if the receipt scanner view was closed before saving finished.
4. Failed delete from either the popup menu or long-press menu shows `"Something went wrong"` and clears pending state so the item's checkbox is re-enabled.
5. Add or update widget test(s) under `test/` verifying these recovery paths.""",
    },

    "T6_flow_rollback": {
        "hints": [
            "lib/interfaces/i_collection_repository.dart",
            "lib/repositories/collection_repository.dart",
            "lib/services/collection_service.dart",
            "lib/services/purchase_history_service.dart",
            "lib/services/sync_status.dart",
            "lib/views/collection_detail_view.dart",
        ],
        "precise": """### Issue: Withdraw recorded purchase when an offline-queued shopping removal is later rejected by the server

**Context**
To keep shopping-list checkoffs responsive offline, `SyncStatus.queue` returns once the write is queued locally, and `CollectionDetailView` records the bought item in `PurchaseHistoryService`. However, if the server later rejects that queued removal after the timeout, the recorded purchase remains in history even though the item was never actually removed on the server.

**Relevant area**
`lib/services/sync_status.dart`, `lib/interfaces/i_collection_repository.dart`, `lib/repositories/collection_repository.dart`, `lib/services/collection_service.dart`, `lib/services/purchase_history_service.dart`, `lib/views/collection_detail_view.dart`.

**Acceptance Criteria**
1. Add an optional named callback `void Function()? onRejected` to:
   - `SyncStatus.queue(Future<void> Function() write, {void Function()? onRejected})`
   - `ICollectionRepository.removeProduct` and `ICollectionRepository.removeProducts` (and `CollectionRepository` implementation)
   - `CollectionService.removeProductFromCollection` (and batch removal if applicable)
2. In `SyncStatus.queue`: invoke `onRejected` **only** when a write fails **after** the acknowledgement timeout (not when it succeeds, and not when it throws synchronously/before the timeout where the caller already receives the rethrown error). Still decrement `pendingWrites` cleanly.
3. In `PurchaseHistoryService`: support withdrawing a previously recorded purchase entry (serialized with record operations so concurrent writes do not race).
4. In `CollectionDetailView`: when checking off a shopping-list item, wire `onRejected` on `removeProductFromCollection` so that if the server rejects the removal later, the recorded purchase is withdrawn from `PurchaseHistoryService` and the UI updates to no longer show that withdrawn purchase.
5. Add or update unit/widget tests under `test/` covering `SyncStatus` late-rejection reporting and shopping purchase withdrawal.""",
        "terse": """### Issue: Server-rejected shopping removals leave phantom purchases in history

Shopping list removals return early while queued offline, and the bought item gets recorded in purchase history. If the server later rejects the queued removal, we need to report the late rejection via an optional `onRejected` callback through `SyncStatus`, `CollectionRepository`, and `CollectionService`, and withdraw the recorded purchase from `PurchaseHistoryService`. Add tests.""",
        "cold": """### Issue: Withdraw recorded purchase when an offline-queued shopping removal is later rejected by the server

**Acceptance Criteria**
1. Add optional named `void Function()? onRejected` to `SyncStatus.queue`, `ICollectionRepository.removeProduct` / `removeProducts`, `CollectionRepository`, and `CollectionService.removeProductFromCollection`.
2. `SyncStatus.queue` calls `onRejected` only when a queued write fails after the acknowledgement timeout (not on success, and not when an error is rethrown before timeout).
3. `PurchaseHistoryService` can withdraw a recorded purchase cleanly (serialized with recording).
4. When a shopping-list checkoff removal is rejected later, `CollectionDetailView` withdraws the recorded purchase so it disappears from history.
5. Add or update unit/widget tests under `test/` covering late rejection and purchase withdrawal.""",
    },

    "T7_data_tx": {
        "hints": [
            "lib/repositories/collection_repository.dart",
            "lib/views/collection_detail_view.dart",
        ],
        "precise": """### Issue: Never fall back after a Firestore membership transaction stages writes, and count resolved products in delete sheet

**Context**
1. In `CollectionRepository._writeMembership`, if a Firestore transaction exceeds the 2-second `_membershipTimeout` **after** an attempt has already staged its writes (`tx.update` / `tx.set`), falling back to a queued `document.update` causes a race where the staged transaction commit lands later and overwrites subsequent edits.
2. In `CollectionDetailView`, the collection delete sheet decides whether the collection is empty using raw `productIds.length` instead of resolved products, so a collection containing only dangling/deleted product IDs shows non-empty delete options instead of the empty-collection confirmation (`FilledButton`).

**Relevant area**
`lib/repositories/collection_repository.dart`, `lib/views/collection_detail_view.dart`.

**Acceptance Criteria**
1. In `CollectionRepository._writeMembership`:
   - If the transaction exceeds `_membershipTimeout` **before** any attempt has staged writes, continue to fall back to `queue` (and prevent any late attempt/retry from staging writes after fallback).
   - Once any attempt **has staged writes**, **never** fall back to `queue` even if the commit takes longer than `_membershipTimeout`; instead await the real transaction outcome (`document.update` must NOT be called).
   - Permission and validation (`StateError`) errors still never fall back.
2. In `CollectionDetailView`: base the delete sheet's item count / empty state on the resolved products (matching the header), so a collection with only dangling product IDs presents the empty-collection delete flow (with its `FilledButton` delete action).
3. Add or update unit/widget tests under `test/` covering both the staged-write no-fallback invariant and the dangling-IDs empty delete sheet.""",
        "terse": """### Issue: Collection membership transactions fall back after staging writes, and dangling IDs break delete sheet

In `CollectionRepository`, a slow Firestore membership transaction that already staged writes can hit the deadline and fall back to a queued write, risking overwriting later edits; once writes are staged it must wait for the real commit instead of falling back. Also, the collection delete sheet should count resolved products (like the header) so collections with only dangling IDs get the empty delete sheet. Add tests.""",
        "cold": """### Issue: Never fall back after a Firestore membership transaction stages writes, and count resolved products in delete sheet

**Acceptance Criteria**
1. In `CollectionRepository`, if a membership transaction misses `_membershipTimeout` before staging writes, fall back to the queued write and stop late attempts from staging; once any attempt has staged writes, never fall back to the queued write and instead await the real transaction outcome.
2. Permission and validation errors never fall back.
3. In `CollectionDetailView`, the delete sheet counts resolved products (like the header) so a collection containing only dangling product IDs offers the empty-collection delete confirmation (`FilledButton`).
4. Add or update unit/widget tests under `test/` covering both behaviors.""",
    },

    "T8_infra_rules": {
        "hints": [
            "firestore.rules",
            "firestore-rules/tests/firestore.rules.test.js",
        ],
        "precise": """### Issue: Allow owners to list rawEvents and enforce userCommand payload schema in firestore.rules

**Context**
Two security-rule updates are needed for `owners/{ownerId}/rawEvents/{eventId}` in `firestore.rules`:
1. The app now queries the owner's `rawEvents` subcollection (e.g. filtering receipts by `source == 'receipt'`), which requires `list` permission in addition to `get` for the owner while keeping other users denied and preserving create-only semantics (no `update` or `delete`).
2. `rawEvents` with `source == 'userCommand'` must validate the `userCommandPayload` contract from `raw-event.schema.json`.

**Relevant area**
`firestore.rules` and `firestore-rules/tests/firestore.rules.test.js`.
To run the local Firestore rules test suite in this snapshot:
`firebase emulators:exec --only firestore --project demo-foodsavr "npm --prefix firestore-rules test"`
(note: if port 8080 is busy on the host, configure a free localhost port in `firebase.json` or `FIRESTORE_EMULATOR_HOST`, and restore `firebase.json` if you edited it).

**Acceptance Criteria**
1. Owners can `get` and `list` their own `owners/{ownerId}/rawEvents` documents (including `.where('source', '==', ...)` queries); other users cannot `get`, `list`, or `create` them; `update` and `delete` remain `false`.
2. Non-`userCommand` events (`receipt`, `loyaltyApi`, `order`, `barcode`, `freeText`) keep their existing validation rules unchanged.
3. When `request.resource.data.source == 'userCommand'`, enforce ALL of:
   - `provider` key is present and equals `null`.
   - `payload` is a map containing all required keys `['type', 'productId', 'quantity']` and ONLY allowed keys `['type', 'productId', 'quantity', 'expirationDate', 'productName', 'barcode', 'category', 'reason', 'dismissesEventId']`.
   - `payload.type in ['consumed', 'discarded', 'dismissed']`.
   - `payload.productId is string && payload.productId.size() > 0`.
   - `payload.quantity is int && payload.quantity >= 1`.
   - If `payload.type == 'dismissed'`, `payload.dismissesEventId` must be present, a `string`, and non-empty (`size() > 0`).
4. Update `firestore-rules/tests/firestore.rules.test.js` with tests verifying owner listing and valid/invalid `userCommand` cases (and remove/update any obsolete test asserting owners cannot list their own `rawEvents`).""",
        "terse": """### Issue: Allow owner listing and validate userCommand payloads in firestore.rules

Update `firestore.rules` for `owners/{ownerId}/rawEvents/{eventId}` so owners can list their own events (while others stay denied and events remain create-only), and validate `source == 'userCommand'` events (null `provider`, allowed payload keys, required `type` in consumed/discarded/dismissed, non-empty `productId`, positive integer `quantity`, and non-empty `dismissesEventId` when `type == 'dismissed'`). Update the Jest rules tests.""",
        "cold": """### Issue: Allow owners to list rawEvents and enforce userCommand payload schema in firestore.rules

**Acceptance Criteria**
1. Owners can `get` and `list` their own `owners/{ownerId}/rawEvents` documents; other users cannot `get`, `list`, or `create`; `update` and `delete` stay `false`.
2. Non-`userCommand` rawEvents keep their existing validation rules.
3. When `source == 'userCommand'`: `provider` must be present and `null`; `payload` must have required keys `['type', 'productId', 'quantity']` and only allowed keys `['type', 'productId', 'quantity', 'expirationDate', 'productName', 'barcode', 'category', 'reason', 'dismissesEventId']`; `type in ['consumed', 'discarded', 'dismissed']`; `productId` non-empty string; `quantity` integer `>= 1`; and when `type == 'dismissed'`, `dismissesEventId` must be a non-empty string.
4. Update the Firestore rules test suite to verify owner listing and valid/invalid `userCommand` rules.""",
    },
}

with open(OUT, "w") as f:
    json.dump(PROMPTS, f, indent=2)
print(f"Wrote {len(PROMPTS)} task prompt sets to {OUT}")
