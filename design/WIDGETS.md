# WIDGETS — Current-State App Components (`lib/`)

**`WIDGETS` = the real Flutter components currently shipped in `lib/widgets/` and `lib/views/`.** [PAGES.md](PAGES.md) remains the approved target end state. This inventory lists every current surface, then records only real gaps against `PAGES`. Live Widgetbook stories sit beside those target renders; target PNGs are not regenerated to copy today's UI.

Unshipped target pieces (scan-first add, batch expiry capture) stay listed as gaps. They are not current `lib/` surfaces.

## Current views (`lib/views/`)

| Current view | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `ActivityView` | `lib/views/activity_view.dart` | Newest-first inventory history with revert. | A11 Activity |
| `AddProductToCollectionView` | `lib/views/add_product_to_collection_view.dart` | Adds an existing or new product to a collection. | — |
| `AuthView` | `lib/views/auth_view.dart` | Email and social sign-in and sign-up. | — |
| `BarcodeScanView` | `lib/views/barcode_scan_view.dart` | Camera barcode scan that resolves a catalog or local product. | — |
| `BatchExpiryView` | `lib/views/batch_expiry_view.dart` | Registers expiry dates for many products in one session. | — |
| `BetaRedeemView` | `lib/views/beta_redeem_view.dart` | Redeems a single-use beta invite. | — |
| `CatalogHubView` | `lib/views/catalog_hub_view.dart` | Consumer catalog hub of shared GTIN products with household ownership. | C8 |
| `CatalogJobsView` | `lib/views/catalog_jobs_view.dart` | Debug surface for shared-catalog enrichment jobs. | — |
| `CatalogProductDetailView` | `lib/views/catalog_product_detail_view.dart` | Read-only shared catalog product with household stock bridge and add actions. | C9 |
| `CatalogReviewQueueView` | `lib/views/catalog_review_queue_view.dart` | Admin queue of unpublished global-registry candidates. | C9 admin review |
| `ChangelogView` | `lib/views/changelog_view.dart` | User-facing changelog grouped by date, shown as a modal. | F3 About |
| `CollectionDetailScaffold` | `lib/views/collection_detail_base.dart` | Shared load, rename, delete, and selection state for collection detail screens. | A11 |
| `CollectionDetailView` | `lib/views/collection_detail_view.dart` | Opens inventory or shopping-list detail for a collection. | A11 |
| `CollectionListView` | `lib/views/collection_list_view.dart` | Lists inventories or shopping lists, with kickstart when empty. | A11 Inventory / Shopping |
| `DashboardView` | `lib/views/dashboard_view.dart` | Home: date subtitle, quick actions, loyalty tile, insights, expiry, collections. | A12 |
| `DeleteAccountView` | `lib/views/delete_account_view.dart` | Confirms and runs account deletion. | — |
| `DynamicCollectionView` | `lib/views/dynamic_collection_view.dart` | Opens the inventory or shopping-list collection list for a type. | A11 |
| `EntryDetailView` | `lib/views/entry_detail_view.dart` | Stock detail of one inventory entry: expiry, used/thrown away, location. | C7 |
| `ExpiryReviewView` | `lib/views/expiry_review_view.dart` | Reviews items whose expiry dates are estimates. | — |
| `ExpiryScanView` | `lib/views/expiry_scan_view.dart` | OCR-scans a printed expiry date. | — |
| `ExpiryTrackingView` | `lib/views/expiry_tracking_view.dart` | Standalone expiry tracking surface for the expiry mode. | — |
| `ImportView` | `lib/views/import_view.dart` | Intake Import surface: every way into the app, including grocery stores. | — |
| `InventoryDetailView` | `lib/views/inventory_detail_view.dart` | Current stock, expiry status, and stock actions for one inventory. | A11 Inventory |
| `LandingPageView` | `lib/views/landing_page_view.dart` | Signed-out entry with Get started and guest access. | — |
| `LegalDocumentView` | `lib/views/legal_document_view.dart` | Terms or privacy document modal. | F3 About |
| `LoyaltyCardsView` | `lib/views/loyalty_cards_view.dart` | Checkout cards with offline EAN-13 barcodes, rotating QR codes, and store connections. | — |
| `MainNavigationView` | `lib/views/main_navigation_view.dart` | ModeFab on compact and medium; AppNavigationRail from expanded (`>= 840`) plus breadcrumbs. | A11 |
| `NotFoundView` | `lib/views/not_found_view.dart` | Shown when a path matches no route. | — |
| `OpenSourceLicensesView` | `lib/views/open_source_licenses_view.dart` | Searchable bundled-package license list with SPDX chips and a verbatim notice reader. | F12 |
| `PendingItemsView` | `lib/views/pending_items_view.dart` | Keep, discard, match, or edit uncertain receipt lines. | A5 |
| `ProductDetailView` | `lib/views/product_detail_view.dart` | Personal product with household batches, history, read-only floor, and catalog link. | C7 |
| `ProductFormView` | `lib/views/product_form_view.dart` | Create or edit a product, including lookup and expiry drafts. | — |
| `ProductListView` | `lib/views/product_list_view.dart` | All-products list with query, sort, view mode, and selection. | A11 Inventory / Expiry |
| `ProfileView` | `lib/views/profile_view.dart` | Signed-in account, sign-in methods, sign out, and removal; embedded in Settings. | F3 Account |
| `PurchaseHistoryView` | `lib/views/purchase_history_view.dart` | What the owner bought, newest first. | — |
| `ReceiptListView` | `lib/views/receipt_list_view.dart` | Registered receipts, newest first. | A5 |
| `ReceiptScanView` | `lib/views/receipt_scan_view.dart` | Camera receipt scan and ingest into a chosen inventory. | A5 |
| `SelectProductsView` | `lib/views/select_products_view.dart` | Picks products to add to a collection. | — |
| `SettingsView` | `lib/views/settings_view.dart` | Single-page Settings column: account, appearance, functionality, data and connections, and about. | F3 |
| `ShoppingListDetailView` | `lib/views/shopping_list_detail_view.dart` | Items to buy, check-off, quick import, and purchase history. | A11 Shopping / B1 |
| `SplashView` | `lib/views/splash_view.dart` | Startup splash matching the pre-boot HTML loader. | — |
| `TransferManagementView` | `lib/views/transfer_management_view.dart` | Moves stock between storage locations. | — |
| `WasteInsightView` | `lib/views/waste_insight_view.dart` | Waste insight with weekly history. | — |
| `WebAccessView` | `lib/views/web_access_view.dart` | Store integration web session. | — |

## Current widgets (`lib/widgets/`)

### `activity/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `ActivityTile` | `lib/widgets/activity/activity_tile.dart` | One feed row: what happened, who did it and when, with its revert action. | A11 Activity |
| `DomainActivityTile` | `lib/widgets/activity/activity_tile.dart` | One feed row for a domain history event, with its domain revert action. | A11 Activity |

### `auth/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `AuthFormFields` | `lib/widgets/auth/auth_form_fields.dart` | AuthFormFields | — |
| `AuthHeader` | `lib/widgets/auth/auth_header.dart` | AuthHeader | — |
| `AuthStatusMessages` | `lib/widgets/auth/auth_status_messages.dart` | AuthStatusMessages | — |
| `AuthSubmitButton` | `lib/widgets/auth/auth_submit_button.dart` | AuthSubmitButton | — |
| `AuthToggleButton` | `lib/widgets/auth/auth_toggle_button.dart` | AuthToggleButton | — |
| `BrandLogo` | `lib/widgets/auth/brand_logo.dart` | The LettMat leaf badge and wordmark. | — |
| `GuestSignInButton` | `lib/widgets/auth/guest_sign_in_button.dart` | Signs in as a guest and opens the dashboard | — |
| `LegalAgreementNotice` | `lib/widgets/auth/legal_agreement_notice.dart` | States that signing in or creating an account accepts the legal documents. | — |
| `PublicPageLinks` | `lib/widgets/auth/public_page_links.dart` | PublicPageLinks | — |
| `SocialAuthSection` | `lib/widgets/auth/social_auth_section.dart` | Google and Facebook sign-in buttons on the auth screen. | — |
| `SocialLoginButton` | `lib/widgets/auth/social_login_button.dart` | SocialLoginButton | — |

### `collection/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `AccountKickstartCard` | `lib/widgets/collection/account_kickstart_card.dart` | Welcomes an account without collections or products and offers registration. | A11 / A12 |
| `AddTextItemField` | `lib/widgets/collection/add_text_item_field.dart` | A field that adds typed shopping-list items without creating products. | A11 / A12 |
| `CollectionCard` | `lib/widgets/collection/collection_card.dart` | CollectionCard | A11 / A12 |
| `CollectionHeader` | `lib/widgets/collection/collection_header.dart` | Header widget for collection detail view | A11 / A12 |
| `CollectionKickstartCard` | `lib/widgets/collection/collection_kickstart_card.dart` | The empty state for a user without any collection of type. | A11 / A12 |
| `CollectionQuickActions` | `lib/widgets/collection/collection_quick_actions.dart` | Quick actions for a collection widget: open it, or add to it without opening it. | A11 / A12 |
| `CreateCollectionButton` | `lib/widgets/collection/create_collection_button.dart` | Creates a type collection under a default name and opens it for renaming. | A11 / A12 |
| `DeleteCollectionSheet` | `lib/widgets/collection/delete_collection_sheet.dart` | DeleteCollectionSheet | A11 / A12 |
| `QuickImportShopping` | `lib/widgets/collection/quick_import_shopping_dialog.dart` | Modal for pasting or typing a free-form shopping list and importing all detected items in one step. | A11 / A12 |
| `RenameTextItemDialog` | `lib/widgets/collection/rename_text_item_dialog.dart` | Asks for a new name for a free-text shopping-list item. | A11 / A12 |
| `ShoppingListItemCard` | `lib/widgets/collection/shopping_list_item_card.dart` | A shopping-list row that keeps the bought toggle visible at all times and exposes QuickActions (also on the trailing menu button). | A11 / A12 |
| `SwipeToRemove` | `lib/widgets/collection/swipe_to_remove.dart` | Removes the list row child when it is swiped away | A11 / A12 |

### `common/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `ActionDock` | `lib/widgets/common/action_dock.dart` | Groups actions on one edge and gives content the rest of the row | A11 chrome |
| `AdaptiveSheet` | `lib/widgets/common/adaptive_sheet.dart` | Presents one body widget as a modal bottom sheet on Compact windows and as a centered dialog on Medium and Expanded windows | A11 chrome |
| `AppBreadcrumbs` | `lib/widgets/common/app_breadcrumbs.dart` | Full-width breadcrumb bar around nested routes on medium and expanded windows. | A11 chrome |
| `AppNavigationRail` | `lib/widgets/common/app_navigation_rail.dart` | Material 3 navigation rail with optional extended labels, footer, and task bar. | A11 chrome |
| `AppRefreshIndicator` | `lib/widgets/common/app_refresh_indicator.dart` | A native wrapper for pull-to-refresh functionality | A11 chrome |
| `AppUpdateBanner` | `lib/widgets/common/app_update_banner.dart` | Shows a persistent refresh banner above every route when the running web build differs from the deployed release, so stale screens withou... | A11 chrome |
| `AppZoomWrapper` | `lib/widgets/common/app_zoom_wrapper.dart` | Wraps the app root to provide app-wide zoom in/out and responsive desktop theme adaptation | A11 chrome |
| `ContentConstraint` | `lib/widgets/common/content_constraint.dart` | Centers child content and limits its width. | A11 chrome |
| `SliverContentConstraint` | `lib/widgets/common/content_constraint.dart` | Sliver counterpart that centers slivers in a width-limited column. | A11 chrome |
| `DismissibleBanner` | `lib/widgets/common/dismissible_banner.dart` | Shared in-app notification banner that automatically hides when visible becomes `false` (fulfilled intent) and always renders an access... | A11 chrome |
| `DocumentBody` | `lib/widgets/common/document_body.dart` | Renders the small Markdown subset used by bundled documents: `##` and `###` headings, `-` or `*` bullets and `**bold**`. | A11 chrome |
| `EmptyStateWidget` | `lib/widgets/common/empty_state_widget.dart` | Reusable empty state widget with reliably centered copy and optional action controls across mobile, tablet, and wide desktop viewports. | A11 chrome |
| `ErrorStateWidget` | `lib/widgets/common/error_state_widget.dart` | Reusable error state widget | A11 chrome |
| `FeatureModuleResolverScope` | `lib/widgets/common/feature_module_resolver_scope.dart` | Hands the live resolution of resolver to the entry points below it as a FeatureModuleScope | A11 chrome |
| `InlineSubmitField` | `lib/widgets/common/inline_submit_field.dart` | A text field with its submit button inside | A11 chrome |
| `KickstartCard` | `lib/widgets/common/kickstart_card.dart` | An actionable empty state: explains what is missing and offers the ways to start | A11 chrome |
| `LettMatLogo` | `lib/widgets/common/lettmat_logo.dart` | Displays the LettMat leaf mark on a transparent background. | A11 chrome |
| `ModeFab` | `lib/widgets/common/mode_fab.dart` | Floating mode switcher pill with popover, scroll-tuck peek, collapse when one or fewer modes remain, and custom mode entries. | A11 |
| `MasterDetailLayout` | `lib/widgets/common/master_detail_layout.dart` | Shows master beside detail on expanded windows and master alone otherwise (also while enabled is false, e.g | A11 chrome |
| `NavigationCard` | `lib/widgets/common/navigation_card.dart` | Reusable navigation card widget with responsive radii and desktop hover/focus interaction affordances. | A11 chrome |
| `PendingSyncBanner` | `lib/widgets/common/pending_sync_banner.dart` | A slim dismissible banner with the number of local changes waiting to sync: writes the server has not acknowledged and barcode lookups qu... | A11 chrome |
| `PwaInstallBanner` | `lib/widgets/common/pwa_install_banner.dart` | Material 3 banner card that prompts web users to install LettMat as a PWA | A11 chrome |
| `PwaInstallSheet` | `lib/widgets/common/pwa_install_banner.dart` | Manual PWA installation guide when the browser has no native install prompt. | A11 chrome |
| `QuickActions` | `lib/widgets/common/quick_actions.dart` | Long-press or right-click menu of quick actions around a child. | A11 chrome |
| `RefreshOnReturn` | `lib/widgets/common/refresh_on_return.dart` | Calls onReturn when child becomes visible again, such as a kept-alive navigation tab or a route that was covered, so data changed els... | A11 chrome |
| `RetryScaffold` | `lib/widgets/common/retry_scaffold.dart` | A scaffold that wraps a view with built-in retry logic, pull-to-refresh, and error state management. | A11 chrome |
| `SearchField` | `lib/widgets/common/search_field.dart` | SearchField | A11 chrome |
| `UrlModalDialog` | `lib/widgets/common/url_modal_dialog.dart` | Small centered modal frame backed by a URL route. | A11 chrome |

### `dashboard/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `DashboardActionButton` | `lib/widgets/dashboard/dashboard_action_button.dart` | One entry point in the dashboard quick actions | A12 |
| `DashboardCollectionsSection` | `lib/widgets/dashboard/dashboard_collections_section.dart` | The user's inventories or shopping lists as a dashboard section, with the kickstart for creating the first one. | A12 |
| `DashboardEntryPoints` | `lib/widgets/dashboard/dashboard_entry_points.dart` | The dashboard quick actions: the ways to add, import and export data that the user has turned on, plus Import, which always stays | A12 |
| `DashboardExportDialog` | `lib/widgets/dashboard/dashboard_export_dialog.dart` | Exports data from a modal, so the user stays on the dashboard. | A12 |
| `DashboardInsightsSection` | `lib/widgets/dashboard/dashboard_insights_section.dart` | Compact statistics about the user's products, expiries, shopping lists and receipts | A12 |
| `DashboardReadOnlyEmpty` | `lib/widgets/dashboard/dashboard_readonly_empty.dart` | Empty `My data` floor when editing modules are off | A12 |
| `DashboardSectionGrid` | `lib/widgets/dashboard/dashboard_section_grid.dart` | Dashboard sections in rows | A12 |
| `DashboardStoredItemsSection` | `lib/widgets/dashboard/dashboard_stored_items_section.dart` | Read-only stored items with delete and a Settings link | A12 |
| `dashboardSummary` | `lib/widgets/dashboard/dashboard_summary.dart` | Concrete dashboard subtitle citing items, dates, stores, and counts | A12 |
| `EstimatedCountBanner` | `lib/widgets/dashboard/estimated_count_banner.dart` | How many items have an estimated expiry date | A12 |
| `ExpiredItemsSection` | `lib/widgets/dashboard/expired_items_section.dart` | Expired products, oldest first, shown above "Expiring Soon" | A12 |
| `ExpiringItemCard` | `lib/widgets/dashboard/expiring_item_card.dart` | Dashboard row for a product that is expiring soon or already expired | A12 |
| `ExpiringSoonSection` | `lib/widgets/dashboard/expiring_soon_section.dart` | In-window products as a use-first nudge, soonest first | A12 |
| `InsightTile` | `lib/widgets/dashboard/insight_tile.dart` | One compact dashboard statistic | A12 |

### `expiry/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `AddExpirySheet` | `lib/widgets/expiry/add_expiry_sheet.dart` | Bottom sheet that captures an expiry date and quantity in one step. | A11 Expiry / C7 |
| `BatchExpiryStep` | `lib/widgets/expiry/batch_expiry_step.dart` | Second step of a batch session: the chosen product, its expiry date and quantity, and the save action. | A11 Expiry / C7 |
| `BatchProductStep` | `lib/widgets/expiry/batch_product_step.dart` | First step of a batch session: scan a product, find one of the user's own, or start a new one by typing its name. | A11 Expiry / C7 |
| `ExpiryDateInput` | `lib/widgets/expiry/expiry_date_input.dart` | A calendar picker with a separate camera action on OCR-capable devices. | A11 Expiry / C7 |
| `RegisteredExpiryList` | `lib/widgets/expiry/registered_expiry_list.dart` | The expiries saved so far in a batch session, newest first. | A11 Expiry / C7 |

### `history/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `PurchaseHistoryLine` | `lib/widgets/history/purchase_history_lines.dart` | One kept product on the purchase history surface. | — |
| `PurchaseHistoryTile` | `lib/widgets/history/purchase_history_tile.dart` | One purchase history row: name, when, source, and spend when known | — |

### `insights/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `UsageBar` | `lib/widgets/insights/usage_bar.dart` | A labeled figure above a bar filling value / largest of the width. | A12 |
| `WasteInsightCard` | `lib/widgets/insights/waste_insight_card.dart` | The dashboard card for used and thrown-away units | A12 |
| `WasteSummary` | `lib/widgets/insights/waste_summary.dart` | The current period's figures, trend and most discarded categories. | A12 |
| `WeeklyWasteBars` | `lib/widgets/insights/weekly_waste_bars.dart` | Used and thrown-away units per week, newest first, on one shared scale. | A12 |

### `inventory/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `BulkActions` | `lib/widgets/inventory/bulk_actions.dart` | Runs the actions of selection mode and offers Undo | A11 |
| `ListQueryControls` | `lib/widgets/inventory/list_query_controls.dart` | ListQueryControls | A11 |
| `ListSortMenu` | `lib/widgets/inventory/list_sort_menu.dart` | The active sort mode as header text; tapping it picks another one. | A11 |
| `SelectableItem` | `lib/widgets/inventory/selectable_item.dart` | An item card in selection mode: a tap anywhere toggles it, and the card's own controls are off | A11 |
| `SelectionBar` | `lib/widgets/inventory/selection_bar.dart` | The header of selection mode: how many of the items shown are selected, ways to select more, and what to do with them | A11 |

### `landing/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `LandingFeature` | `lib/widgets/landing/landing_feature.dart` | One value proposition on the landing page. | — |

### `pending/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `PendingItemTile` | `lib/widgets/pending/pending_item_tile.dart` | One withheld receipt line: the printed text, what it resembles among the user's products, the product its stock is added to, and the coun... | A5 |
| `PendingReviewCard` | `lib/widgets/pending/pending_review_card.dart` | The withheld lines of one receipt with its store and date, a line selection and the action that adds the kept lines and discards the rest. | A5 |

### `product/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `AddProductQuickActions` | `lib/widgets/product/add_product_quick_actions.dart` | Gives an add button every way to register products on long-press, while child keeps its default tap | C7 / lists |
| `BarcodeFeedback` | `lib/widgets/product/barcode_feedback.dart` | Inline feedback on the barcode being typed. | C7 / lists |
| `BarcodeScannerOverlay` | `lib/widgets/product/barcode_scanner_overlay.dart` | BarcodeScannerOverlay | C7 / lists |
| `CameraBlockedView` | `lib/widgets/product/camera_blocked_view.dart` | A CameraPermissionCard filling a scanner screen that has no camera. | C7 / lists |
| `CameraPermissionCard` | `lib/widgets/product/camera_permission_card.dart` | Explains why the camera cannot be used and what the user can do about it. | C7 / lists |
| `CompactLocationCard` | `lib/widgets/product/compact_location_card.dart` | CompactLocationCard | C7 / lists |
| `EstimatedExpiryIndicator` | `lib/widgets/product/estimated_expiry_indicator.dart` | Subtle non-prefix visual cue shown beside an estimated expiry date (#681) | C7 / lists |
| `ExpiriesSection` | `lib/widgets/product/expiries_section.dart` | The dated stock batches of a registration draft, each removable. | C7 / lists |
| `GlobalEssentialsPicker` | `lib/widgets/product/global_essentials_picker.dart` | Searchable, category-filterable picker for the global essentials catalog | C7 / lists |
| `MultiScanPanel` | `lib/widgets/product/multi_scan_panel.dart` | MultiScanPanel | C7 / lists |
| `OcrScannerOverlay` | `lib/widgets/product/ocr_scanner_overlay.dart` | Decorative viewfinder overlay framing printed expiry dates in `ExpiryScanView`. | C7 / lists |
| `ProductCardCompact` | `lib/widgets/product/product_card_compact.dart` | ProductCardCompact | C7 / lists |
| `ProductCardDetails` | `lib/widgets/product/product_card_details.dart` | ProductCardDetails | C7 / lists |
| `CatalogFactsList` | `lib/widgets/product/catalog_facts_list.dart` | Read-only shared GTIN facts for a catalog product. | C9 |
| `CatalogProductRow` | `lib/widgets/product/catalog_product_row.dart` | One shared-catalog product on the catalog hub. | C8 |
| `HouseholdStockBridge` | `lib/widgets/product/household_stock_bridge.dart` | Household stock status on a catalog product. | C9 |
| `ProductHistorySection` | `lib/widgets/product/product_history_section.dart` | History events that mention one personal product. | C7 |
| `StockBatchRow` | `lib/widgets/product/stock_batch_row.dart` | One household stock batch on the personal product screen. | C7 |
| `ProductCardNormal` | `lib/widgets/product/product_card_normal.dart` | ProductCardNormal | C7 / lists |
| `ProductDetailItem` | `lib/widgets/product/product_detail_item.dart` | Reusable widget for displaying a single detail item with icon, label and value | C7 / lists |
| `ProductDetailsCard` | `lib/widgets/product/product_details_card.dart` | Card widget displaying detailed product information | C7 / lists |
| `ProductIcon` | `lib/widgets/product/product_icon.dart` | Expressive, image-free visual badge for any grocery product | C7 / lists |
| `ProductListItem` | `lib/widgets/product/product_list_item.dart` | ProductListItem | C7 / lists |
| `ProductLookupPanel` | `lib/widgets/product/product_lookup_panel.dart` | Looks products up by barcode or by name and lists catalog candidates. | C7 / lists |
| `ProductSaveErrorBanner` | `lib/widgets/product/product_save_error_banner.dart` | Inline error shown inside the product form's dialog or sheet. | C7 / lists |
| `ProductSelectItem` | `lib/widgets/product/product_select_item.dart` | ProductSelectItem | C7 / lists |
| `ProductStatusStyle` | `lib/widgets/product/product_status_style.dart` | Color, icon and message for a ProductStatus. | C7 / lists |
| `QuantitySection` | `lib/widgets/product/quantity_section.dart` | QuantitySection | C7 / lists |
| `StockActionButtons` | `lib/widgets/product/stock_actions.dart` | Used and thrown-away buttons; disabled while out of stock. | C7 / lists |
| `StockActionGestures` | `lib/widgets/product/stock_actions.dart` | Swipe and quick-action gestures that mark stock used or thrown away. | C7 / lists |
| `ViewModeToggle` | `lib/widgets/product/view_mode_toggle.dart` | ViewModeToggle | C7 / lists |
| `WebBarcodeScanner` | `lib/widgets/product/web_barcode_scanner.dart` | Live barcode preview for browsers, where the camera plugin cannot feed ML Kit | C7 / lists |

### `receipt/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `GroceryImportNotice` | `lib/widgets/receipt/grocery_import_notice.dart` | Explains grocery-history use before the user imports or connects a store. | A5 |
| `ReceiptDetailsSheet` | `lib/widgets/receipt/receipt_details_sheet.dart` | Bottom sheet with the details of one receipt and, where they still exist, the names of its products. | A5 |
| `ReceiptListTile` | `lib/widgets/receipt/receipt_list_tile.dart` | One compact receipt row: store, date and item count. | A5 |
| `ReceiptPhotoScan` | `lib/widgets/receipt/receipt_photo_scan.dart` | Scans a receipt from a photo: take or choose one, check the items that were read, then add them. | A5 |

### `settings/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `AboutSection` | `lib/widgets/settings/about_section.dart` | App installation, legal documents, the changelog, open-source licenses and the app version | F3 / F12 |
| `ActionEdgeSettings` | `lib/widgets/settings/action_edge_section.dart` | The functionality preference for which edge action groups dock to (#804). | F3 |
| `ShowModeButtonSettings` | `lib/widgets/settings/show_mode_button_settings.dart` | Functionality switch that hides the compact and medium mode button. | A11 / F3 |
| `AddPasswordForm` | `lib/widgets/settings/add_password_form.dart` | Sets a password and links it to the signed-in account. | F3 |
| `AppearanceSection` | `lib/widgets/settings/appearance_section.dart` | Theme and language, each switched with a shorthand toggle | F3 |
| `CameraAccessTile` | `lib/widgets/settings/camera_access_tile.dart` | The camera preference with its current status and what to do next. | F3 |
| `CatalogReviewSection` | `lib/widgets/settings/catalog_review_section.dart` | Settings entry to the global-registry review queue, visible to admins. | F3 |
| `ConnectedBadge` | `lib/widgets/settings/connected_badge.dart` | Status badge of a linked sign-in provider. | F3 |
| `CustomModeSheet` | `lib/widgets/settings/custom_mode_sheet.dart` | Adaptive sheet for adding or editing a state-constrained custom mode. | F13 |
| `DashboardActionSettings` | `lib/widgets/settings/dashboard_action_section.dart` | Lets the user choose which optional dashboard actions appear under Quick Actions (#810) | F3 |
| `DataExportSection` | `lib/widgets/settings/data_export_section.dart` | Exports the user's data: one tap on compact windows, granular selection on wider ones. | F3 |
| `DomainLifecycleSection` | `lib/widgets/settings/domain_lifecycle_section.dart` | Lets the user pause and resume the domains they control (ADR 0013) | F3 |
| `exportCollectionTypeLabel` | `lib/widgets/settings/export_collection_type_label.dart` | Localized inventory or shopping-list label for export. | F3 |
| `ExportFormatToggle` | `lib/widgets/settings/export_format_toggle.dart` | Chooses between CSV and JSON; the selected segment shows the active one. | F3 |
| `ExportQuickPicker` | `lib/widgets/settings/export_quick_picker.dart` | Compact export: everything in one tap, or tap a single list. | F3 |
| `ExportSelectionPanel` | `lib/widgets/settings/export_selection_panel.dart` | Granular export for wide windows: everything, some, or one. | F3 |
| `AppModeSection` | `lib/widgets/settings/app_mode_section.dart` | Bundled app-mode picker for module UI visibility only (#952) | F3 |
| `FeatureModulesSection` | `lib/widgets/settings/feature_modules_section.dart` | Lets the user hide the feature modules they do not use (ADR 0008) | F3 |
| `FunctionalitySection` | `lib/widgets/settings/functionality_section.dart` | How the app behaves: windows, action placement, modules, domains, camera access, store connections, and Show mode button. | F3 |
| `ModeConfigRow` | `lib/widgets/settings/mode_config_row.dart` | Settings row for one predefined mode (enable, Root or Sole mode lock, reorder), plus `CustomModeConfigRow` for custom modes with edit and delete. | F13 |
| `ModeSwitcherSection` | `lib/widgets/settings/mode_switcher_section.dart` | Inline Mode switcher card: predefined modes, up to three custom modes with Undo, FAB edge, and start mode. | F13 |
| `BehaviorSettings` | `lib/widgets/settings/functionality_section.dart` | Account-synced behavior preferences. | F3 |
| `PasswordActionTile` | `lib/widgets/settings/password_action_tile.dart` | "Add password" for accounts that only sign in through a social provider, and "Forgot password" for accounts that have one | F3 |
| `passwordErrorMessage` | `lib/widgets/settings/password_error_message.dart` | Explains why adding or resetting a password failed. | F3 |
| `PasswordResetForm` | `lib/widgets/settings/password_reset_form.dart` | Emails a password reset link. | F3 |
| `PasswordSheetBody` | `lib/widgets/settings/password_sheet_body.dart` | Layout of the small password modals: title, fields, error and actions. | F3 |
| `SegmentedPill` | `lib/widgets/settings/segmented_pill.dart` | One choice of a SegmentedPill: visible as label or icon, and named semanticLabel for assistive technology and tooltips. | F3 |
| `SettingsActionRow` | `lib/widgets/settings/settings_action_row.dart` | A settings row whose action is its own control | F3 |
| `SettingsIcon` | `lib/widgets/settings/settings_icon.dart` | The circular leading icon of a settings row. | F3 |
| `SettingsRowSubtitle` | `lib/widgets/settings/settings_row_subtitle.dart` | Context or status under a settings row title | F3 |
| `SettingsRowTitle` | `lib/widgets/settings/settings_row_title.dart` | The title of a settings row | F3 |
| `SettingsSection` | `lib/widgets/settings/settings_section.dart` | A titled card of settings rows separated by dividers. | F3 |
| `SettingsSectionId` | `lib/widgets/settings/settings_section_id.dart` | One sub-section of the single settings entry point. | F3 |
| `SettingsTaskBar` | `lib/widgets/settings/settings_task_bar.dart` | Language, theme and sign-out on the wide-window task bar (feedback #21). | F3 |
| `SettingsTile` | `lib/widgets/settings/settings_tile.dart` | A settings row that is tappable as a whole. | F3 |
| `LicenseFilterBar` | `lib/widgets/settings/license_filter_bar.dart` | Search field and SPDX chips for the licenses list. | F12 |
| `LicenseList` | `lib/widgets/settings/license_list.dart` | Package list with search, SPDX chips, and a result-count subtitle. | F12 |
| `LicenseRow` | `lib/widgets/settings/license_row.dart` | One package in the open-source licenses list. | F12 |
| `LicenseTextViewer` | `lib/widgets/settings/license_text_viewer.dart` | Verbatim license notice with a copy action. | F12 |
| `LanguageTogglePill` | `lib/widgets/settings/shorthand_toggles.dart` | Switches the app language between Norwegian and English in one tap. | F3 |
| `ThemeTogglePill` | `lib/widgets/settings/shorthand_toggles.dart` | Switches between the light, system and dark theme in one tap. | F3 |
| `SocialConnectionsSection` | `lib/widgets/settings/social_connections_section.dart` | Shows which social sign-in providers the account has, and links the rest. | F3 |
| `SocialProviderTile` | `lib/widgets/settings/social_provider_tile.dart` | One social sign-in provider: connected with its account, or connectable. | F3 |

### `transfer/`

| Current widget | Path | Current role | `PAGES` mapping |
| --- | --- | --- | --- |
| `LocationCard` | `lib/widgets/transfer/location_card.dart` | LocationCard | — |
| `LocationHeader` | `lib/widgets/transfer/location_header.dart` | LocationHeader | — |
| `LocationSectionHeader` | `lib/widgets/transfer/location_section_header.dart` | LocationSectionHeader | — |

## Gaps against `PAGES`

Only surfaces that still differ from the approved target are listed here. Surfaces with no `PAGES` target in this epic are inventory-only above.

### 1. Shell, Navigation & Breadcrumbs

| Current widget / view | Path | Current behavior | Gap vs `PAGES` (`A11`) | Target PR |
| --- | --- | --- | --- | --- |
| `MainNavigationView` | `lib/views/main_navigation_view.dart` | `NavigationBar` on compact; `AppNavigationRail` from **medium** (`>= 600`). Destinations: Dashboard, Inventory, Shopping (module-gated) and Settings. Extended rail labels from `1200`. | Replace compact bottom bar and medium rail with `ModeFab`; start rail at **expanded** (`>= 840`); auto-collapse when `<= 1` mode | PR 3 |
| `AppNavigationRail` | `lib/widgets/common/app_navigation_rail.dart` | Fixed Dashboard / Inventory / Shopping items, Settings footer, `LettMatLogo` when extended, and `SettingsTaskBar` language/theme/sign-out | Dynamic ordered mode list, count badges, *More* divider, Settings footer without the duplicate theme/language task bar | PR 3 |
| `AppBreadcrumbs` | `lib/widgets/common/app_breadcrumbs.dart` | Full-width bar on medium/expanded when `crumbs.length > 1`; hidden on compact. Segment keys cover current routes (`dashboard`, `my-inventory`, `shopping-lists`, `import`, `registry`, `activity`, `settings`, `licenses`, …) | Root mode path (`Dashboard`, `Inventory`, `My data`), compact inline trail when nested, and a segment key for `mode-switcher` | PR 2 |
| `SettingsTaskBar` | `lib/widgets/settings/settings_task_bar.dart` | Language, theme, and sign-out on the wide-window rail | PAGES Settings lives in the single-page column; rail chrome should not duplicate theme/language | PR 3 |
| `ModeFab` | `lib/widgets/common/mode_fab.dart` | Floating mode switcher pill with popover, More views, edge pref, collapse, scroll-tuck peek, Functionality permanent hide, and custom modes | Live count badges per mode | PR 3 |

### 2. Dashboard Cards & Adaptive Variants

| Current widget / view | Path | Current behavior | Gap vs `PAGES` (`A12`) | Target PR |
| --- | --- | --- | --- | --- |
| `DashboardView` | `lib/views/dashboard_view.dart` | Title, localized date subtitle, `DashboardEntryPoints`, optional loyalty-cards tile, empty-account kickstart, use-first expiry sections when expiries exist, insights, inventory and shopping collections | Concrete item/count summary; all 6 ADR 0008 states (`single-mode-inventory`, `all-off-readonly` / `My data`, `empty-all-off`) | PR 4 |
| `DashboardEntryPoints` / `DashboardActionButton` | `lib/widgets/dashboard/dashboard_entry_points.dart`, `dashboard_action_button.dart` | Configurable quick actions; Import always stays | Mode-aware kickstarters without repeating insight CTAs | PR 4 |
| `DashboardInsightsSection` / `InsightTile` / `WasteInsightCard` | `lib/widgets/dashboard/dashboard_insights_section.dart`, `insight_tile.dart`, `lib/widgets/insights/waste_insight_card.dart` | Conditional stat tiles (zero figures omitted), optional waste card, suggestion strip when not use-first, estimated-count banner | Dynamic column count matching enabled sibling modules; hide strip on zero-data first run; concrete item/store hints | PR 4 |
| `ExpiringSoonSection` / `ExpiredItemsSection` / `ExpiringItemCard` | `lib/widgets/dashboard/expiring_soon_section.dart`, `expired_items_section.dart`, `expiring_item_card.dart` | Separate expiry blocks; expired banner on the dashboard; use-first order when expiries exist | Unified `Use first` preview on Dashboard linking to `Dashboard › Expiry` (`Open Expiry`) | PR 4 |
| `DashboardCollectionsSection` / `DashboardSectionGrid` | `lib/widgets/dashboard/dashboard_collections_section.dart`, `dashboard_section_grid.dart` | Collection cards; medium/expanded two-column rows | Mode-gated `To buy` (with `Suggested` banner when `autoShoppingList` is on) and `Inventory` preview cards | PR 4 |
| `AccountKickstartCard` / `CollectionKickstartCard` / `KickstartCard` | `lib/widgets/collection/account_kickstart_card.dart`, `collection_kickstart_card.dart`, `lib/widgets/common/kickstart_card.dart` | Static first-run and empty-collection prompts | Module-gated concrete kickstarters (`Scan a receipt`, `Pick everyday staples`, `Add one product`, `Paste a shopping list`) without repeating insight CTAs | PR 4 |

### 3. Lists, Search & Mode Projections

| Current widget / view | Path | Current behavior | Gap vs `PAGES` (`A11`) | Target PR |
| --- | --- | --- | --- | --- |
| `ProductListView` / `InventoryDetailView` / `ProductListItem` / `ProductCardCompact` / `ProductCardNormal` / `ProductCardDetails` / `ViewModeToggle` | `lib/views/product_list_view.dart`, `inventory_detail_view.dart`, `lib/widgets/product/product_list_item.dart`, `product_card_compact.dart`, `product_card_normal.dart`, `product_card_details.dart`, `view_mode_toggle.dart` | Varied row heights and trailing controls; compact / normal / details view modes | Standardize 60px row anatomy, expiry and location chips, inline `+ Add expiry` (gated by `expiryTracking`), 48px targets | PR 5 |
| `CollectionListView` / `ShoppingListDetailView` / `ShoppingListItemCard` / `AddTextItemField` | `lib/views/collection_list_view.dart`, `shopping_list_detail_view.dart`, `lib/widgets/collection/shopping_list_item_card.dart`, `add_text_item_field.dart` | Per-list cards, bought toggle, free-text add | Unified `To buy` + `Suggested` reason rows inside `Dashboard › Shopping` with store filter chips | PR 5 |
| `ListQueryControls` / `SearchField` / `ListSortMenu` | `lib/widgets/inventory/list_query_controls.dart`, `lib/widgets/common/search_field.dart`, `lib/widgets/inventory/list_sort_menu.dart` | Search field sits above category/status chips; sort is a separate header menu | Consistent `SearchFilter` order (chips + sort above search field, 52px input height, `outlineVariant` border) | PR 5 |
| `ActivityView` / `ActivityTile` | `lib/views/activity_view.dart`, `lib/widgets/activity/activity_tile.dart` | Standalone history tiles with revert | Consistent 64px action row inside `Dashboard › Activity` with inline revert metadata | PR 5 |
| `EmptyStateWidget` | `lib/widgets/common/empty_state_widget.dart` | Centered empty copy and optional actions | Mode empty states keep breadcrumbs and `ModeFab` with concrete copy | PR 5 |
| `AdaptiveSheet` / `InlineSubmitField` | `lib/widgets/common/adaptive_sheet.dart`, `inline_submit_field.dart` | Bottom sheet on compact, `560px` dialog on wide; inline submit field for lightweight adds | Reuse for `Add custom mode`; keep single close button (`specs/user-stories.md`) | PR 5 / PR 9 |

### 4. Personal (`inventory`) & Global (`catalog`) Products

| Current widget / view | Path | Current behavior | Gap vs `PAGES` (`C7`, `C9`) | Target PR |
| --- | --- | --- | --- | --- |
| `EntryDetailView` / `ProductDetailsCard` | `lib/views/entry_detail_view.dart`, `lib/widgets/product/product_details_card.dart` | Inventory-entry detail still mixes stock summary, quantity, and expiry | Align entry detail with personal product batches (`C7`) | PR 6 |
| `ExpiriesSection` / `StockActions` / `QuantitySection` | `lib/widgets/product/expiries_section.dart`, `stock_actions.dart`, `quantity_section.dart` | Draft batch list, used/thrown-away swipe and buttons, quantity steppers | List swipe still uses Used / Thrown away; personal product uses `Mark 1 used` | PR 6 |

### 5. Settings, Licenses & Mode Switcher Configuration

| Current widget / view | Path | Current behavior | Gap vs `PAGES` (`F3`, `F12`, `F13`) | Target PR |
| --- | --- | --- | --- | --- |
| `SettingsView` / `SettingsSectionId` / `ProfileView` | `lib/views/settings_view.dart`, `settings_section_id.dart`, `lib/views/profile_view.dart` | Single-page centered column: profile, merged appearance, inline mode switcher, functionality, data export, connections, and merged about | Matches `F3` / `F13` | — |
| `AppearanceSection` / `LanguageTogglePill` / `ThemeTogglePill` | `lib/widgets/settings/appearance_section.dart`, `shorthand_toggles.dart` | Unified Appearance card with theme and language toggle pills | Theme (`System | Light | Dark`) and Language (`English | Norsk`) segmented pills | — |
| `FunctionalitySection` / `FeatureModulesSection` / `DomainLifecycleSection` / `ActionEdgeSettings` / `DashboardActionSettings` / `ShowModeButtonSettings` | `lib/widgets/settings/functionality_section.dart`, `feature_modules_section.dart`, `domain_lifecycle_section.dart`, `action_edge_section.dart`, `dashboard_action_section.dart`, `show_mode_button_settings.dart` | Functionality controls on the single-page Settings column including `Show mode button` | Matches `F3` | — |
| `DataExportSection` / `SocialConnectionsSection` | `lib/widgets/settings/data_export_section.dart`, `social_connections_section.dart` | Data export and social connections on the single-page column | Fold into one **Data & connections** group | — |
| `AboutSection` | `lib/widgets/settings/about_section.dart` | Unified About card (`What's new`, `Terms of service`, `Privacy policy`, `Open-source licenses`, `App version`) on the single-page column | Matches `F3` / `F12` | — |
| `OpenSourceLicensesView` / `LicenseRow` / `LicenseTextViewer` | `lib/views/open_source_licenses_view.dart`, `lib/widgets/settings/license_*.dart` | Dedicated `/settings/licenses` route backed lazily by `LicenseRegistry.licenses`, SPDX filter chips, expanded split master-detail | Matches `F12` | — |
| `ModeSwitcherSection` / `ModeConfigRow` / `CustomModeConfigRow` / `CustomModeSheet` | `lib/widgets/settings/mode_switcher_section.dart`, `mode_config_row.dart`, `custom_mode_sheet.dart` | Inline Settings card for predefined mode enable/disable, drag + arrow reorder, `Root` & `Sole mode` locks, `Module off` link, FAB edge, start mode, and up to three custom modes with Undo; `ModeFab` and `AppNavigationRail` follow stored order, edge, and custom modes | Matches `F13` | — |

