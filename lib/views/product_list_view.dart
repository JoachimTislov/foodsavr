import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../constants/material3_config.dart';
import '../controllers/item_selection_controller.dart';
import '../controllers/list_query.dart';
import '../controllers/list_query_state.dart';
import '../controllers/collection_preferences_controller.dart';
import '../controllers/preferences_controller.dart';
import '../models/action_edge.dart';
import '../controllers/product_list_controller.dart';
import '../domains/intake/api.dart';
import '../domains/inventory/api.dart';
import '../widgets/inventory/bulk_actions.dart';
import '../widgets/inventory/list_query_controls.dart';
import '../widgets/inventory/selectable_item.dart';
import '../widgets/inventory/selection_bar.dart';
import '../models/stocked_product.dart';
import '../service_locator.dart';
import '../services/bulk_items_service.dart';
import '../services/camera_capability.dart';
import '../models/custom_mode.dart';
import '../services/collection_service.dart';
import '../services/mode_switcher_preferences.dart';
import '../services/feature_module_registry.dart';
import '../services/owned_stock.dart';
import '../services/product_service.dart';
import '../utils/startup_loader.dart';
import '../widgets/product/product_card_compact.dart';
import '../widgets/common/action_dock.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/common/master_detail_layout.dart';
import '../widgets/common/retry_scaffold.dart';
import 'product_form_view.dart';
import '../widgets/product/product_card_normal.dart';
import '../widgets/product/product_card_details.dart';
import '../utils/product_add_helper.dart';
import '../utils/view_mode_helper.dart';
import '../widgets/product/view_mode_toggle.dart';
import '../widgets/product/stock_actions.dart';
import 'product_detail_view.dart';
import 'receipt_scan_view.dart';
import '../utils/user_error.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../widgets/collection/quick_import_shopping_dialog.dart';
import '../widgets/product/add_product_quick_actions.dart';
import '../constants/stock_status.dart';
import '../domains/catalog/api.dart';
import '../utils/registration_mirror.dart';
import '../contracts/ids.dart';

class ProductListView extends StatefulWidget {
  final bool showGlobalProducts;

  final ListSort? initialSort;
  final ProductStatus? initialStatus;

  const ProductListView({
    super.key,
    this.showGlobalProducts = false,
    this.initialSort,
    this.initialStatus,
  });

  @override
  State<ProductListView> createState() => _ProductListViewState();
}

class _ProductListViewState extends State<ProductListView> {
  late final ProductListController _controller;
  late final ListQueryState _query;
  late final CollectionPreferencesController _preferences;
  late final PreferencesController? _layoutPreferences;
  StockedProduct? _selected;
  final _selection = ItemSelectionController();
  bool _canScan = false;
  bool _canScanReceipts = false;
  bool _moving = false;

  @override
  void initState() {
    super.initState();
    getIt<CameraCapability>().hasCamera().then((canScan) {
      if (mounted && canScan) setState(() => _canScan = true);
    });
    // The receipt FAB stays hidden where the platform cannot scan (#1251).
    getIt<CameraCapability>().canScanReceipts().then((canScan) {
      if (mounted && canScan) setState(() => _canScanReceipts = true);
    });
    _controller = ProductListController(
      productService: getIt<ProductService>(),
      stock: getIt<OwnedStock>(),
      collectionService: getIt<CollectionService>(),
      authService: getIt(),
      showGlobalProducts: widget.showGlobalProducts,
    );
    _preferences = getIt<CollectionPreferencesController>();
    _layoutPreferences = getIt.isRegistered<PreferencesController>()
        ? getIt<PreferencesController>()
        : null;
    _query = ListQueryState(
      widget.showGlobalProducts ? 'global' : 'products.${_controller.userId}',
      linkSort: widget.initialSort,
      linkStatus: widget.initialStatus,
    );
  }

  @override
  void dispose() {
    _query.dispose();
    _selection.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _fetchProducts({bool forceRefresh = false}) async {
    await Future.wait([
      _query.restore(),
      _controller.load(forceRefresh: forceRefresh),
    ]);
    if (!mounted) return;
    if (!widget.showGlobalProducts &&
        getIt.isRegistered<ModeSwitcherService>()) {
      getIt<ModeSwitcherService>().applyProjection(
        _query,
        CustomModeBaseView.inventory,
      );
    }
    _controller.setViewMode(_query.viewMode);
    _syncSelection();
    if (_controller.inventoryLoadError != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'product.inventoryLoadError'.tr(
              namedArgs: {'error': '${_controller.inventoryLoadError}'},
            ),
          ),
        ),
      );
    }
  }

  // Points the detail pane at the reloaded product, or closes it if gone.
  void _syncSelection() {
    final selected = _selected;
    if (selected == null) return;
    final current = _controller.products
        .where((p) => p.id == selected.id)
        .firstOrNull;
    setState(() => _selected = current);
  }

  Future<void> _reloadProductsAfterMutation() async {
    try {
      await _fetchProducts();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('product.errorLoading'.tr())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final title = widget.showGlobalProducts
        ? 'dashboard.globalProducts'.tr()
        : 'product.all_products'.tr();
    final scansReceipts =
        !widget.showGlobalProducts &&
        _controller.userId != null &&
        _canScanReceipts &&
        FeatureModuleScope.offersUi(context, FeatureModuleIds.receiptScan);
    // Without a camera or barcode scanning the flow opens manual entry, so
    // the button must not promise a scanner.
    final scansBarcodes =
        _canScan &&
        FeatureModuleScope.offersUi(context, FeatureModuleIds.barcodeScan);
    final writesOn =
        !widget.showGlobalProducts &&
        FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory);

    final master = RetryScaffold(
      errorMessage: 'product.errorLoading'.tr(),
      onRefresh: () => _fetchProducts(forceRefresh: true),
      onFirstLoad: () {
        if (getIt.isRegistered<StartupLoaderGate>()) {
          getIt<StartupLoaderGate>().ready();
        }
      },
      fetchOnInit: true,
      isBodyScrollable: true,
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (scansReceipts)
            FloatingActionButton.extended(
              heroTag: 'receipt_scan_fab',
              onPressed: () async {
                final userId = _controller.userId;
                if (userId == null) return;
                var reloaded = false;
                final ingested = await ReceiptScanView.show(
                  context,
                  userId: userId,
                  onIngested: (_) {
                    reloaded = true;
                    if (mounted) unawaited(_reloadProductsAfterMutation());
                  },
                );
                if (ingested == true && !reloaded && mounted) {
                  await _reloadProductsAfterMutation();
                }
              },
              icon: const Icon(Icons.receipt_long),
              label: Text('receipt.scanShort'.tr()),
            ),
          if (scansReceipts) const SizedBox(height: 12),
          if (writesOn)
            AddProductQuickActions(
              productAdd: getIt<ProductAddHelper>(),
              quickImport: getIt<QuickImportShopping>(),
              camera: getIt<CameraCapability>(),
              onChanged: () async {
                if (mounted) await _reloadProductsAfterMutation();
              },
              child: FloatingActionButton.extended(
                heroTag: 'product_list_fab',
                onPressed: () async {
                  final result = await getIt<ProductAddHelper>()
                      .startAddProductFlow(context);
                  if (result == true && mounted) {
                    await _reloadProductsAfterMutation();
                  }
                },
                icon: Icon(scansBarcodes ? Icons.qr_code_scanner : Icons.add),
                label: Text(
                  scansBarcodes
                      ? 'product.scanBarcode'.tr()
                      : 'product.add'.tr(),
                ),
              ),
            ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          _controller,
          _query,
          _preferences,
          _selection,
          ?_layoutPreferences,
        ]),
        builder: (context, _) => _buildBody(context, theme, colorScheme, title),
      ),
    );
    final selected = _selected;
    return MasterDetailLayout(
      master: master,
      detail: selected == null
          ? null
          : ProductDetailView(
              key: ObjectKey(selected),
              product: selected,
              onChanged: () {
                if (mounted) _reloadProductsAfterMutation();
              },
              onDeleted: () {
                setState(() => _selected = null);
                _reloadProductsAfterMutation();
              },
            ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    String title,
  ) {
    final expiryOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.expiryTracking,
    );
    final writesOn =
        !widget.showGlobalProducts &&
        FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory);
    final products = _controller.queryProducts(
      expiryOn ? _query.query : _query.query.withoutExpiryFilters(),
      _preferences.expiringSoonDays,
    );
    final viewMode = _controller.viewMode;
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (_selection.isActive)
          PinnedHeaderSliver(
            child: SelectionBar(
              selection: _selection,
              items: products,
              expiringSoonDays: _preferences.expiringSoonDays,
              byStatus: expiryOn,
              onMove: writesOn
                  ? () => _changeSelected(products, move: true)
                  : null,
              onDelete: () => _changeSelected(products, move: false),
              actionEdge: _layoutPreferences?.actionEdge ?? ActionEdge.trailing,
            ),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(
              left: AppBreadcrumbs.handlesBack(context)
                  ? Material3Config.spacing16
                  : Material3Config.spacing4,
              top: MediaQuery.paddingOf(context).top + Material3Config.spacing4,
              right: Material3Config.spacing8,
              bottom: Material3Config.spacing4,
            ),
            child: Row(
              children: [
                if (!AppBreadcrumbs.handlesBack(context)) ...[
                  IconButton(
                    icon: const Icon(Icons.arrow_back),
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: Material3Config.spacing8),
                ],
                Expanded(
                  child: ActionDock(
                    edge: _layoutPreferences?.actionEdge ?? ActionEdge.trailing,
                    content: Text(
                      title,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    actions: [
                      if (widget.showGlobalProducts)
                        IconButton(
                          tooltip: 'catalog.jobs.tooltip'.tr(),
                          icon: const Icon(Icons.sync),
                          onPressed: () =>
                              context.push('/dashboard/catalog-jobs'),
                        ),
                      ViewModeToggle(
                        viewMode: viewMode,
                        onModeChanged: (mode) {
                          _query.update(() => _query.viewMode = mode);
                          _controller.setViewMode(mode);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: ListQueryControls(
            state: _query,
            products: _controller.products,
            collections: _controller.collections,
            showExpiryFilters: expiryOn,
          ),
        ),
        if (products.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateWidget(
              icon: Icons.inventory_2_outlined,
              title: _controller.products.isEmpty
                  ? 'product.noProductsFound'.tr()
                  : 'listQuery.noMatches'.tr(),
              subtitle: _controller.products.isEmpty
                  ? 'product.addFirst'.tr()
                  : 'listQuery.noMatchesSubtitle'.tr(
                      namedArgs: {'count': '${_controller.products.length}'},
                    ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.only(
              top: viewMode == ProductViewMode.compact ? 4 : 8,
              bottom: 80,
            ),
            sliver: SliverList.builder(
              itemCount: products.length,
              itemBuilder: (context, index) {
                final product = products[index];
                final card = _buildProductCard(product);
                if (widget.showGlobalProducts) return card;
                if (_selection.isActive) {
                  return SelectableItem(
                    key: ValueKey(product.id),
                    label: product.name,
                    selected: _selection.contains(product.id),
                    onToggle: () => _selection.toggle(product.id),
                    child: card,
                  );
                }
                if (!writesOn) return card;
                final stockActions = getIt.isRegistered<InventoryApi>()
                    ? StockActions.inventory(
                        getIt<InventoryApi>(),
                        getIt<UserErrors>(),
                        entries: getIt.isRegistered<InventoryEntryApi>()
                            ? getIt<InventoryEntryApi>()
                            : null,
                        receiptLines:
                            getIt.isRegistered<IntakeReceiptLineTracker>()
                            ? getIt<IntakeReceiptLineTracker>()
                            : null,
                      )
                    : StockActions(
                        getIt<ProductService>(),
                        getIt<UserErrors>(),
                      );
                return StockActionGestures(
                  onSelect: () => _selection.select([product.id]),
                  actions: stockActions,
                  product: product,
                  onChanged: () {
                    if (mounted) _reloadProductsAfterMutation();
                  },
                  child: card,
                );
              },
            ),
          ),
      ],
    );
  }

  Future<void> _changeSelected(
    List<StockedProduct> shown, {
    required bool move,
  }) async {
    final userId = _controller.userId;
    if (userId == null) return;
    final ids = _selection.among(shown.map((product) => product.id));
    final actions = BulkActions(
      getIt<BulkItemsService>(),
      getIt<CollectionService>(),
      getIt<UserErrors>(),
    );
    void reload() {
      if (mounted) _reloadProductsAfterMutation();
    }

    if (!move) {
      await actions.delete(
        context,
        userId: userId,
        productIds: ids,
        onStart: _selection.clear,
        onChanged: reload,
      );
      return;
    }
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return;
    }
    // A second tap must not open another destination dialog.
    if (_moving) return;
    _moving = true;
    try {
      await actions.move(
        context,
        userId: userId,
        productIds: ids,
        moduleId: FeatureModuleIds.inventory,
        onStart: _selection.clear,
        onChanged: reload,
      );
    } finally {
      _moving = false;
    }
  }

  Widget _buildProductCard(StockedProduct product) {
    switch (_controller.viewMode) {
      case ProductViewMode.compact:
        return ProductCardCompact(
          product: product,
          onTap: () => _navigateToProductDetail(product),
        );
      case ProductViewMode.normal:
        return ProductCardNormal(
          product: product,
          onTap: () => _navigateToProductDetail(product),
        );
      case ProductViewMode.details:
        return ProductCardDetails(
          product: product,
          onTap: () => _navigateToProductDetail(product),
          inventoryNames: _controller.productInventories[product.id],
          onEdit: () async {
            final userId = _controller.userId;
            final catalog = getIt.isRegistered<CatalogApi>()
                ? getIt<CatalogApi>()
                : null;
            if (userId == null || catalog == null) return;
            final registration = await registrationOfLegacyProduct(
              catalog: catalog,
              ownerId: OwnerId(userId),
              product: product.product,
            );
            if (!mounted) return;
            final result = await ProductFormView.show(
              context,
              product: registration,
            );
            if (!mounted) return;
            if (result == true) {
              await _reloadProductsAfterMutation();
            }
          },
          onDelete: () {
            _showDeleteConfirmation(product);
          },
        );
    }
  }

  void _navigateToProductDetail(StockedProduct product) {
    if (MasterDetailLayout.isSplit(context)) {
      setState(() => _selected = product);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ProductDetailView(
          product: product,
          onChanged: () {
            if (mounted) _reloadProductsAfterMutation();
          },
        ),
      ),
    );
  }

  void _showDeleteConfirmation(StockedProduct product) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('product.delete'.tr()),
        content: Text(
          'product.deleteConfirmMessage'.tr(namedArgs: {'name': product.name}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              try {
                final userId = _controller.userId;
                if (userId != null) {
                  await getIt<OwnedStock>().remove(userId, product.id);
                }
                await getIt<ProductService>().deleteProduct(product.id);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'product.deleted'.tr(namedArgs: {'name': product.name}),
                    ),
                  ),
                );
                await _reloadProductsAfterMutation();
              } catch (e, stack) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      getIt<UserErrors>().message(
                        e,
                        'product.deleteError'.tr(),
                        stack,
                      ),
                    ),
                  ),
                );
              }
            },
            child: Text('common.delete'.tr()),
          ),
        ],
      ),
    );
  }
}
