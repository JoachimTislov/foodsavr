import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:watch_it/watch_it.dart';

import 'product_form_view.dart';
import '../constants/adaptive_layout.dart';
import '../contracts/domain_event.dart';
import '../contracts/ids.dart';
import '../contracts/product_snapshot.dart';
import '../contracts/stock_line.dart';
import '../controllers/collection_preferences_controller.dart';
import '../domains/catalog/api.dart';
import '../domains/history/api.dart';
import '../domains/intake/api.dart';
import '../domains/inventory/api.dart';
import '../domains/shopping_lists/api.dart';
import '../models/inventory_command.dart';
import '../models/product_model.dart';
import '../models/stocked_product.dart';
import '../services/owned_stock.dart';
import '../widgets/common/adaptive_sheet.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/expiry/add_expiry_sheet.dart';
import '../widgets/product/product_details_card.dart';
import '../widgets/product/product_history_section.dart';
import '../widgets/product/stock_actions.dart';
import '../widgets/product/stock_batch_row.dart';
import '../service_locator.dart';
import '../services/collection_service.dart';
import '../services/product_service.dart';
import '../utils/collection_types.dart';
import '../utils/registration_mirror.dart';
import '../interfaces/i_auth_service.dart';
import '../utils/user_error.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../utils/expiry_capture.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../services/feature_module_registry.dart';

class ProductDetailView extends WatchingStatefulWidget {
  final StockedProduct product;

  /// When set, the view is embedded beside a list: it has no back button and
  /// calls this instead of popping once the product was deleted.
  final VoidCallback? onDeleted;

  /// Called after stock was used, thrown away or restored.
  final VoidCallback? onChanged;

  const ProductDetailView({
    super.key,
    required this.product,
    this.onDeleted,
    this.onChanged,
  });

  @override
  State<ProductDetailView> createState() => _ProductDetailViewState();
}

class _ProductDetailViewState extends State<ProductDetailView> {
  late final CollectionService _collectionService;
  late final ProductService _productService;
  late final IAuthService _authService;
  List<String>? _inventoryNames;
  bool _isLoadingInventories = false;
  late StockedProduct _currentProduct;
  List<InventoryEntry> _batches = const [];
  List<DomainEvent> _history = const [];
  CatalogEntry? _catalogMatch;

  @override
  void initState() {
    super.initState();
    _collectionService = getIt<CollectionService>();
    _productService = getIt<ProductService>();
    _authService = getIt<IAuthService>();
    _currentProduct = widget.product;
    _loadInventories();
    _loadBatches();
    _loadHistory();
    _loadCatalogMatch();
  }

  Future<void> _loadInventories() async {
    final userId = _authService.getUserId();
    if (userId == null) return;

    setState(() => _isLoadingInventories = true);
    try {
      final inventories = await _collectionService.getInventoriesByProductId(
        userId,
        _currentProduct.id,
      );
      if (mounted) {
        setState(() {
          _inventoryNames = inventories.map((c) => c.name).toList();
          _isLoadingInventories = false;
        });
      }
    } catch (e, stack) {
      debugPrint('Failed to load inventories: $e\n$stack');
      if (mounted) {
        setState(() => _isLoadingInventories = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'product.inventoryLoadError'.tr(namedArgs: {'error': '$e'}),
            ),
          ),
        );
      }
    }
  }

  bool _ownsEntry(InventoryEntry entry) =>
      entry.product.productId.value == _currentProduct.id ||
      entry.legacyProductId == _currentProduct.id ||
      (_currentProduct.barcode != null &&
          entry.product.barcode == _currentProduct.barcode);

  Future<void> _loadBatches() async {
    if (!getIt.isRegistered<InventoryEntryApi>()) return;
    final userId = _authService.getUserId() ?? _currentProduct.userId;
    if (userId.isEmpty) return;
    try {
      final entries = await getIt<InventoryEntryApi>().listEntries(
        OwnerId(userId),
      );
      if (!mounted) return;
      setState(() {
        _batches = [
          for (final entry in entries)
            if (_ownsEntry(entry) && entry.quantity > 0) entry,
        ];
      });
    } catch (e, stack) {
      debugPrint('Failed to load batches: $e\n$stack');
    }
  }

  Future<void> _loadHistory() async {
    if (!getIt.isRegistered<HistoryApi>()) return;
    final userId = _authService.getUserId() ?? _currentProduct.userId;
    if (userId.isEmpty) return;
    try {
      final events = await getIt<HistoryApi>().query(
        HistoryQuery(ownerId: OwnerId(userId), limit: 50),
      );
      if (!mounted) return;
      setState(() {
        _history = [
          for (final event in events)
            if (_eventMentions(event, _currentProduct.id)) event,
        ];
      });
    } catch (e, stack) {
      debugPrint('Failed to load history: $e\n$stack');
    }
  }

  static bool _eventMentions(DomainEvent event, String productId) {
    bool lineHas(StockLine line) => line.product.productId.value == productId;
    return switch (event) {
      StockAdded(:final lines) ||
      StockConsumed(:final lines) ||
      StockDiscarded(:final lines) => lines.any(lineHas),
      ItemBought(:final line) || ItemBuyRejected(:final line) => lineHas(line),
      _ => false,
    };
  }

  Future<void> _loadCatalogMatch() async {
    final barcode = _currentProduct.barcode;
    if (barcode == null || barcode.isEmpty) return;
    if (!getIt.isRegistered<CatalogApi>()) return;
    try {
      final global = await getIt<CatalogApi>().listGlobal();
      if (!mounted) return;
      setState(() {
        _catalogMatch = global
            .where((entry) => entry.barcode == barcode || entry.id == barcode)
            .firstOrNull;
      });
    } catch (e, stack) {
      debugPrint('Failed to load catalog match: $e\n$stack');
    }
  }

  Future<void> _edit() async {
    final product = _currentProduct;
    final userId = _authService.getUserId();
    if (userId == null) return;
    final catalog = getIt.isRegistered<CatalogApi>()
        ? getIt<CatalogApi>()
        : null;
    if (catalog == null) return;
    final registration = await registrationOfLegacyProduct(
      catalog: catalog,
      ownerId: OwnerId(userId),
      product: product.product,
    );
    if (!mounted) return;
    final result = await ProductFormView.show(context, product: registration);
    if (result == true && mounted) await _refresh();
  }

  Future<void> _refresh() async {
    final updated = await _productService.getProductById(_currentProduct.id);
    if (!mounted) return;
    if (updated != null) {
      await _show(updated);
    } else if (getIt.isRegistered<OwnedStock>()) {
      await _show(_currentProduct.product);
    }
    _loadInventories();
    _loadBatches();
    _loadHistory();
  }

  /// Shows [catalog] with its inventory batches when stock is available.
  Future<void> _show(Product catalog) async {
    var stocked = StockedProduct(product: catalog);
    if (getIt.isRegistered<OwnedStock>()) {
      final rows = await getIt<OwnedStock>().list(
        catalog.userId,
        forceRefresh: true,
      );
      stocked =
          rows.where((row) => row.id == catalog.id).firstOrNull ?? stocked;
    }
    if (!mounted) return;
    setState(() => _currentProduct = stocked);
  }

  VoidCallback get _stockChanged {
    // Captured: an undo can arrive after this state was disposed.
    final onChanged = widget.onChanged;
    return () => onChanged?.call();
  }

  bool get _canAddExpiry =>
      FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory) &&
      FeatureModuleScope.isEnabled(context, FeatureModuleIds.expiryTracking);

  Future<void> _addExpiry() async {
    if (!_canAddExpiry) return;
    final input = await AddExpirySheet.show(
      context,
      expiryCapture: getIt<ExpiryCapture>(),
    );
    if (input == null || !mounted || !_canAddExpiry) return;
    try {
      if (getIt.isRegistered<InventoryEntryApi>()) {
        final ownerId = _authService.getUserId() ?? _currentProduct.userId;
        await getIt<InventoryEntryApi>().addEntry(
          OwnerId(ownerId),
          product: _currentProduct.snapshot,
          quantity: input.quantity,
          operationId: OperationId(
            'add-expiry-${_currentProduct.id}-${DateTime.now().microsecondsSinceEpoch}',
          ),
          expiryDate: input.date,
          registeredAt: DateTime.now(),
        );
      } else {
        await _productService.addExpiry(
          _currentProduct.id,
          input.date,
          quantity: input.quantity,
        );
      }
      if (!mounted) return;
      await _refresh();
      _stockChanged();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('product.expiryAdded'.tr())));
    } catch (e, stack) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            getIt<UserErrors>().message(e, 'batchExpiry.saveError'.tr(), stack),
          ),
        ),
      );
    }
  }

  StockActions get _stockActions => getIt.isRegistered<InventoryApi>()
      ? StockActions.inventory(
          getIt<InventoryApi>(),
          getIt<UserErrors>(),
          entries: getIt.isRegistered<InventoryEntryApi>()
              ? getIt<InventoryEntryApi>()
              : null,
          receiptLines: getIt.isRegistered<IntakeReceiptLineTracker>()
              ? getIt<IntakeReceiptLineTracker>()
              : null,
        )
      : StockActions(_productService, getIt<UserErrors>());

  Future<void> _markOneUsed() async {
    if (_currentProduct.quantity <= 0) return;
    await _stockActions.perform(
      context,
      _currentProduct,
      InventoryCommandType.consumed,
      quantity: 1,
      onChanged: (_) {
        if (mounted) unawaited(_refresh());
        _stockChanged();
      },
    );
  }

  Future<void> _throwAway() async {
    await _stockActions.perform(
      context,
      _currentProduct,
      InventoryCommandType.discarded,
      onChanged: (_) {
        if (mounted) unawaited(_refresh());
        _stockChanged();
      },
    );
  }

  Future<void> _move() async {
    final userId = _authService.getUserId();
    if (userId == null) return;
    if (!getIt.isRegistered<InventoryEntryApi>()) return;
    final inventories = await _collectionService.getCollectionsForUser(
      userId,
      type: CollectionType.inventory,
    );
    if (!mounted || inventories.isEmpty) return;
    final chosen = await AdaptiveSheet.show<String>(
      context,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'catalog.product.pickLocation'.tr(),
            style: Theme.of(sheetContext).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          for (final inventory in inventories)
            ListTile(
              title: Text(inventory.name),
              onTap: () => Navigator.of(sheetContext).pop(inventory.id),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    try {
      final owner = OwnerId(userId);
      final api = getIt<InventoryEntryApi>();
      for (final batch in _batches) {
        await api.moveEntry(owner, batch.id, locationId: chosen);
      }
      final name = inventories
          .where((inventory) => inventory.id == chosen)
          .map((inventory) => inventory.name)
          .firstOrNull;
      if (!mounted) return;
      await _refresh();
      if (!mounted || name == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'catalog.product.moved'.tr(namedArgs: {'location': name}),
          ),
        ),
      );
    } catch (e, stack) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            getIt<UserErrors>().message(e, 'product.deleteError'.tr(), stack),
          ),
        ),
      );
    }
  }

  Future<void> _addToShopping() async {
    final userId = _authService.getUserId();
    if (userId == null) return;
    if (!getIt.isRegistered<ShoppingListsApi>()) return;
    try {
      final lists = await _collectionService.getCollectionsForUser(
        userId,
        type: CollectionType.shoppingList,
      );
      if (lists.isEmpty) return;
      await getIt<ShoppingListsApi>().addEntry(
        OwnerId(userId),
        listId: lists.first.id,
        product: ProductSnapshot(
          productId: ProductId(_currentProduct.id),
          name: _currentProduct.name,
          barcode: _currentProduct.barcode,
          category: _currentProduct.category,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('catalog.product.addedShopping'.tr())),
      );
    } catch (e, stack) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            getIt<UserErrors>().message(e, 'product.deleteError'.tr(), stack),
          ),
        ),
      );
    }
  }

  Future<void> _openCatalog() async {
    final match = _catalogMatch;
    if (match == null) return;
    await context.push('/dashboard/registry/${Uri.encodeComponent(match.id)}');
  }

  @override
  Widget build(BuildContext context) {
    final product = _currentProduct;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final outOfStock = product.quantity == 0;
    final expiryOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.expiryTracking,
    );
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.inventory,
    );
    final catalogOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.sharedCatalog,
    );
    // Keep the watched preference in the build so expiry windows stay live.
    watchPropertyValue(
      (CollectionPreferencesController c) => c.expiringSoonDays,
    );
    final location = (_inventoryNames == null || _inventoryNames!.isEmpty)
        ? 'product.unknownLocation'.tr()
        : _inventoryNames!.join(', ');
    final subtitle = writesOn
        ? 'product.stockBatchesSubtitle'.tr(
            namedArgs: {'location': location, 'count': '${product.quantity}'},
          )
        : 'product.stockBatchesReadonly'.tr(
            namedArgs: {'location': location, 'count': '${product.quantity}'},
          );

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading:
            widget.onDeleted == null && !AppBreadcrumbs.handlesBack(context),
      ),
      floatingActionButton: writesOn && !product.isGlobal && !outOfStock
          ? FloatingActionButton.extended(
              onPressed: _markOneUsed,
              icon: const Icon(Icons.check),
              label: Text('product.markOneUsed'.tr()),
            )
          : null,
      body: SingleChildScrollView(
        child: ContentConstraint(
          maxWidth: AdaptiveLayout.detailMaxWidth,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 96),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: writesOn ? _edit : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: kMinInteractiveDimension,
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: 1,
                      child: Text(
                        product.name,
                        style: theme.textTheme.displaySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 28,
                        ),
                      ),
                    ),
                  ),
                ),
                if (outOfStock) ...[
                  const SizedBox(height: 8),
                  Text(
                    'consumption.outOfStock'.tr(),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'product.stockBatches'.tr(),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!writesOn)
                      TextButton(
                        onPressed: () => context.go('/settings'),
                        child: Text('product.openSettings'.tr()),
                      )
                    else if (_canAddExpiry)
                      TextButton.icon(
                        onPressed: _addExpiry,
                        icon: const Icon(Icons.add),
                        label: Text('product.addExpiryAction'.tr()),
                      ),
                  ],
                ),
                Text(
                  subtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                if (_inventoryNames != null && _inventoryNames!.isNotEmpty)
                  Text(
                    'product.availableIn'.tr(
                      namedArgs: {'inventories': _inventoryNames!.join(', ')},
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.primary,
                    ),
                  ),
                if (_isLoadingInventories)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(),
                  ),
                const SizedBox(height: 12),
                if (_batches.isEmpty)
                  ProductDetailsCard(product: product)
                else
                  for (var i = 0; i < _batches.length; i++)
                    StockBatchRow(
                      index: i + 1,
                      entry: _batches[i],
                      location: location,
                    ),
                const SizedBox(height: 8),
                if (!product.isGlobal && writesOn)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _batches.isEmpty ? null : _move,
                        icon: const Icon(Icons.drive_file_move_outline),
                        label: Text('product.move'.tr()),
                      ),
                      TextButton.icon(
                        onPressed: _addToShopping,
                        icon: const Icon(Icons.add_shopping_cart),
                        label: Text('product.toShopping'.tr()),
                      ),
                      TextButton.icon(
                        onPressed: outOfStock ? null : _throwAway,
                        icon: Icon(
                          Icons.delete_outline,
                          color: colorScheme.error,
                        ),
                        label: Text(
                          'consumption.thrownAway'.tr(),
                          style: TextStyle(color: colorScheme.error),
                        ),
                      ),
                    ],
                  )
                else if (!writesOn)
                  TextButton.icon(
                    onPressed: () => _showDeleteConfirmation(product),
                    icon: Icon(Icons.delete_outline, color: colorScheme.error),
                    label: Text(
                      'product.deleteStoredItem'.tr(),
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
                if (writesOn) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: IconButton(
                      icon: Icon(Icons.delete, color: colorScheme.error),
                      tooltip: 'a11y.deleteProduct'.tr(),
                      onPressed: () => _showDeleteConfirmation(product),
                    ),
                  ),
                ] else
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: IconButton(
                      icon: Icon(Icons.delete, color: colorScheme.error),
                      tooltip: 'a11y.deleteProduct'.tr(),
                      onPressed: () => _showDeleteConfirmation(product),
                    ),
                  ),
                if (catalogOn && _catalogMatch != null) ...[
                  const SizedBox(height: 16),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.public),
                      title: Text('product.catalogLink'.tr()),
                      subtitle: Text(
                        'product.catalogLinkSubtitle'.tr(
                          namedArgs: {
                            'gtin': _catalogMatch!.barcode ?? _catalogMatch!.id,
                          },
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _openCatalog,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                ProductHistorySection(events: _history),
                if (expiryOn && product.expiries.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  ProductDetailsCard(product: product),
                ],
              ],
            ),
          ),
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
                final userId = _authService.getUserId() ?? product.userId;
                if (userId.isNotEmpty && getIt.isRegistered<OwnedStock>()) {
                  await getIt<OwnedStock>().remove(userId, product.id);
                }
                await _productService.deleteProduct(
                  product.id,
                  userId: userId.isEmpty ? null : userId,
                );
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'product.deleted'.tr(namedArgs: {'name': product.name}),
                    ),
                  ),
                );
                final onDeleted = widget.onDeleted;
                if (onDeleted == null) {
                  context.pop(true);
                } else {
                  onDeleted();
                }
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
