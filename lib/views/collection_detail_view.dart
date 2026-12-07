import 'dart:async';
import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../controllers/item_selection_controller.dart';
import '../controllers/list_query_state.dart';
import '../controllers/preferences_controller.dart';
import '../constants/material3_config.dart';
import '../models/collection_model.dart';
import '../models/product_model.dart';
import '../models/shopping_text_item.dart';
import '../constants/product_categories.dart';
import '../utils/collection_types.dart';
import '../utils/product_add_helper.dart';
import '../utils/shopping_list_parser.dart';
import '../routes/page_trail.dart';
import '../service_locator.dart';
import '../utils/user_error.dart';
import '../services/bought_items_service.dart';
import '../services/bulk_items_service.dart';
import '../services/camera_capability.dart';
import '../services/product_service.dart';
import '../services/collection_service.dart';
import '../services/feature_module_registry.dart';
import '../services/purchase_history_service.dart';
import '../widgets/collection/add_text_item_field.dart';
import '../widgets/collection/collection_header.dart';
import '../widgets/collection/rename_text_item_dialog.dart';
import '../widgets/collection/delete_collection_sheet.dart';
import '../widgets/collection/quick_import_shopping_dialog.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/retry_scaffold.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/dashboard/dashboard_entry_points.dart';
import 'add_product_to_collection_view.dart';
import '../widgets/product/add_product_quick_actions.dart';
import '../widgets/inventory/list_sort_menu.dart';
import '../widgets/inventory/bulk_actions.dart';
import '../widgets/inventory/list_query_controls.dart';
import '../widgets/inventory/selectable_item.dart';
import '../widgets/inventory/selection_bar.dart';
import '../widgets/product/product_card_compact.dart';
import '../widgets/product/product_card_details.dart';
import '../widgets/product/product_card_normal.dart';
import '../widgets/product/stock_actions.dart';
import '../widgets/collection/shopping_list_item_card.dart';
import '../widgets/collection/swipe_to_remove.dart';
import '../widgets/product/view_mode_toggle.dart';
import '../utils/view_mode_helper.dart';
import 'product_detail_view.dart';
import 'product_form_view.dart';
import 'receipt_scan_view.dart';

class CollectionDetailView extends StatefulWidget {
  final Collection collection;

  /// When set, the view is embedded beside a list: it has no back button and
  /// reports an edited collection, or null once it was deleted.
  final ValueChanged<Collection?>? onChanged;

  /// Opens with the title in edit mode, for a collection just created.
  final bool startEditingTitle;

  const CollectionDetailView({
    super.key,
    required this.collection,
    this.onChanged,
    this.startEditingTitle = false,
  });

  @override
  State<CollectionDetailView> createState() => _CollectionDetailViewState();
}

class _CollectionDetailViewState extends State<CollectionDetailView> {
  List<Product> _products = [];
  bool _deleting = false;
  late final ProductService _productService;
  late final CollectionService _collectionService;
  late Collection _currentCollection;
  late final ListQueryState _query;
  late final PreferencesController _preferences;
  late final PurchaseHistoryService _history = getIt<PurchaseHistoryService>();
  List<Map<String, dynamic>> _purchaseHistory = const [];
  late final BoughtItemsService _boughtItems = getIt<BoughtItemsService>();

  /// Items ticked off and waiting for "Done shopping".
  Set<String> _checkedIds = {};

  /// Counts tick changes and unsaved ones, so a reload cannot undo them.
  int _tickChanges = 0;
  int _savingTicks = 0;
  bool _moving = false;
  bool _finishing = false;

  /// Products with a change that is still being saved.
  final Set<String> _busyProductIds = {};
  bool _canScan = false;
  final _selection = ItemSelectionController();

  bool get _isShoppingList =>
      _currentCollection.type == CollectionType.shoppingList;

  bool _isTextItem(String id) => _currentCollection.textItems.containsKey(id);

  /// The products and, as unsaved stand-ins, the free-text items in the order
  /// they were added, so both are searched, sorted and shown alike.
  List<Product> get _items {
    final textItems = _currentCollection.textItems;
    return [
      ..._products,
      for (final id in textItems.keys.toList()..sort())
        Product(
          id: id,
          name: textItems[id]!.name,
          description: '',
          userId: _currentCollection.userId,
          nonExpiringQuantity: textItems[id]!.quantity,
          category: ProductCategory.inferFromName(textItems[id]!.name),
        ),
    ];
  }

  @override
  void initState() {
    super.initState();
    _productService = getIt<ProductService>();
    _collectionService = getIt<CollectionService>();
    _currentCollection = widget.collection;
    _preferences = getIt<PreferencesController>();
    getIt<CameraCapability>().hasCamera().then((value) {
      if (mounted) setState(() => _canScan = value);
    });
    _query = ListQueryState(
      'collection.${widget.collection.userId}.${widget.collection.id}',
    );
  }

  @override
  void dispose() {
    _query.dispose();
    _selection.dispose();
    super.dispose();
  }

  Future<void> _refreshCollectionAndProducts() async {
    await _query.restore();
    final updated = await _collectionService.getCollection(
      _currentCollection.id,
    );
    if (updated == null) throw StateError('The collection is unavailable.');
    final (collection, products) = await _collectionService.loadContents(
      updated,
    );
    if (!mounted) return;
    setState(() {
      _currentCollection = collection;
      _products = products;
    });
    await _loadPurchaseHistory();
    if (!_isShoppingList) return;
    final changes = _tickChanges;
    final saving = _savingTicks > 0;
    final checked = await _history.loadChecked(_currentCollection.id);
    if (!mounted || saving || changes != _tickChanges) return;
    setState(() => _checkedIds = checked);
  }

  Future<void> _openAddProducts() async {
    final result = _isShoppingList
        ? await AddProductToCollectionView.show(context, _currentCollection.id)
        : await getIt<ProductAddHelper>().startAddProductFlow(
            context,
            collectionId: _currentCollection.id,
          );
    if (!mounted) return;
    if (result == true) {
      await _refreshCollectionAndProducts();
      if (mounted) widget.onChanged?.call(_currentCollection);
    }
  }

  Future<void> _reloadAndNotify() async {
    await _refreshCollectionAndProducts();
    if (mounted) widget.onChanged?.call(_currentCollection);
  }

  Future<void> _renameCollection(String name) async {
    try {
      final renamed = await _collectionService.rename(_currentCollection, name);
      if (!mounted) return;
      setState(() => _currentCollection = renamed);
      widget.onChanged?.call(renamed);
    } catch (e, stack) {
      _showMessage(
        getIt<UserErrors>().message(e, 'collection.saveError'.tr(), stack),
      );
    }
  }

  Future<void> _openQuickImport() async {
    final result = await getIt<QuickImportShopping>().show(
      context,
      collectionId: _currentCollection.id,
    );
    if (!mounted) return;
    if (result == true) {
      await _refreshCollectionAndProducts();
      if (mounted) widget.onChanged?.call(_currentCollection);
    }
  }

  Future<void> _deleteCollection() async {
    setState(() => _deleting = true);
    try {
      final source = await _collectionService.getCollection(
        _currentCollection.id,
      );
      if (source == null) throw StateError('The collection is unavailable.');
      // Another device may have changed the members since this view loaded.
      // Dangling IDs never count; an unconfirmed result never offers fewer
      // choices than the loaded products need.
      var productCount = _products.length;
      try {
        final (collection, products, :authoritative) = await _collectionService
            .resolveContents(source);
        if (!mounted) return;
        setState(() {
          _currentCollection = collection;
          _products = products;
        });
        productCount = authoritative
            ? products.length
            : math.max(productCount, products.length);
      } on Exception {
        // Keep the loaded count.
      }
      final inventories =
          source.type == CollectionType.shoppingList || productCount == 0
          ? const <Collection>[]
          : await _collectionService.getCollectionsForUser(
              source.userId,
              type: CollectionType.inventory,
            );
      if (!mounted) return;
      final choice = await DeleteCollectionSheet.show(
        context,
        collection: source,
        productCount: productCount,
        destinations: inventories
            .where((item) => item.id != source.id)
            .toList(),
      );
      if (choice == null || !mounted) return;
      if (choice.deleteProducts || choice.destinationId != null) {
        await _productService.deleteCollection(
          source,
          destinationId: choice.destinationId,
        );
      } else {
        await _collectionService.deleteCollectionOnly(source.id);
      }
      // Not awaited: an offline save completes only once the server has it.
      unawaited(_preferences.forgetDefaultInventory(source.id));
      if (!mounted) return;
      final onChanged = widget.onChanged;
      if (onChanged == null) {
        Navigator.of(context).pop(true);
      } else {
        onChanged(null);
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('collection.deleteError'.tr())));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _loadPurchaseHistory() async {
    if (!_isShoppingList) return;
    final history = await _history.load(_currentCollection.userId);
    if (mounted) setState(() => _purchaseHistory = history);
  }

  /// A history failure is reported on its own: the purchase already happened,
  /// so it must not be repeated.
  /// Returns the newest saved entry, or null when nothing was saved.
  Future<Map<String, dynamic>?> _recordPurchases(
    List<Product> products,
    PurchaseSource source,
  ) async {
    if (products.isEmpty) return null;
    try {
      final history = await _history.record(
        _currentCollection.userId,
        products,
        source,
      );
      if (mounted) setState(() => _purchaseHistory = history);
      return history.first;
    } catch (_) {
      _showMessage('collection.purchaseHistoryError'.tr());
      return null;
    }
  }

  /// Undoes [purchase] after the server rejected the item's removal, which
  /// puts the item back on the list.
  Future<void> _withdrawPurchase(Future<Map<String, dynamic>?> purchase) async {
    final entry = await purchase;
    try {
      if (entry != null) {
        final history = await _history.withdraw(
          _currentCollection.userId,
          entry,
        );
        if (mounted) setState(() => _purchaseHistory = history);
      }
      _showMessage('product.saveError'.tr());
      if (mounted) await _refreshCollectionAndProducts();
    } catch (_) {
      _showMessage('collection.purchaseHistoryError'.tr());
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Runs [change] unless another change to [productId] is still pending.
  Future<void> _changeItem(
    String productId,
    Future<void> Function() change,
  ) async {
    if (!_busyProductIds.add(productId)) return;
    // Undo can run after the page was left.
    if (mounted) setState(() {});
    try {
      await change();
    } finally {
      _busyProductIds.remove(productId);
      if (mounted) setState(() {});
    }
  }

  Future<void> _setChecked(String id, bool checked) async {
    final next = {..._checkedIds};
    checked ? next.add(id) : next.remove(id);
    _checkedIds = next;
    _tickChanges++;
    _savingTicks++;
    if (mounted) setState(() {});
    try {
      await _history.saveChecked(_currentCollection.id, _checkedIds);
    } catch (_) {
      _showMessage('common.somethingWentWrong'.tr());
    } finally {
      _savingTicks--;
    }
  }

  /// The inventory bought items go to; null, after telling the user, when
  /// there is none.
  Future<String?> _targetInventory() async {
    final id = await _preferences.resolveDefaultInventoryId(
      userId: _currentCollection.userId,
    );
    if (id == null) _showMessage('shopping.noInventory'.tr());
    return id;
  }

  Future<void> _onBoughtChanged(Product product, bool bought) async {
    // Unticking never moves, also an item ticked before the preference changed.
    if (!bought || !_preferences.moveBoughtImmediately) {
      return _setChecked(product.id, bought);
    }
    final inventoryId = await _targetInventory();
    if (inventoryId == null || !mounted) return;
    await _markBought(product, inventoryId);
    if (mounted) widget.onChanged?.call(_currentCollection);
  }

  Future<void> _finishShopping() async {
    setState(() => _finishing = true);
    try {
      final inventoryId = await _targetInventory();
      if (inventoryId == null) return;
      for (final item in _items) {
        if (!mounted) return;
        if (_checkedIds.contains(item.id)) {
          await _markBought(item, inventoryId);
        }
      }
      if (mounted) widget.onChanged?.call(_currentCollection);
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  Future<void> _markBought(Product product, String inventoryId) =>
      _changeItem(product.id, () async {
        final purchase = Completer<Map<String, dynamic>?>();
        try {
          await _boughtItems.moveToInventory(
            list: _currentCollection,
            inventoryId: inventoryId,
            item: product,
            onRejected: () => unawaited(_withdrawPurchase(purchase.future)),
          );
        } catch (e, stack) {
          _showMessage(
            getIt<UserErrors>().message(e, 'shopping.moveError'.tr(), stack),
          );
          return;
        }
        // The row goes at once, so a failed refresh cannot offer it again.
        _dropRow(product.id);
        await _clearTick(product.id);
        purchase.complete(
          await _recordPurchases([product], PurchaseSource.manual),
        );
        // A failed reload must not stop the remaining moves.
        try {
          if (mounted) await _refreshCollectionAndProducts();
        } catch (_) {
          _showMessage('collection.errorLoadingProducts'.tr());
        }
      });

  /// Forgets the tick of an item that left the list.
  Future<void> _clearTick(String id) async {
    if (_checkedIds.contains(id)) await _setChecked(id, false);
  }

  void _dropRow(String id) {
    if (!mounted) return;
    setState(() {
      _products = [
        for (final item in _products)
          if (item.id != id) item,
      ];
      _currentCollection = _currentCollection.copyWith(
        textItems: {..._currentCollection.textItems}..remove(id),
      );
    });
  }

  /// Takes an item, swiped away or counted down to zero, off the list without
  /// recording a purchase. A product itself is kept, and Undo puts the item
  /// back. [swiped] drops the row before the removal is saved.
  Future<void> _removeFromList(Product item, {bool swiped = false}) =>
      _changeItem(item.id, () async {
        final listId = _currentCollection.id;
        final textItem = _currentCollection.textItems[item.id];
        // A dismissed row must leave the tree at once.
        if (swiped) _dropRow(item.id);
        try {
          if (textItem != null) {
            await _collectionService.removeTextItem(listId, item.id);
          } else {
            await _collectionService.removeProductFromCollection(
              listId,
              item.id,
            );
          }
          if (mounted) await _refreshCollectionAndProducts();
        } catch (_) {
          _showMessage('product.saveError'.tr());
          if (swiped && mounted) await _refreshCollectionAndProducts();
          return;
        }
        await _clearTick(item.id);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'collection.itemRemoved'.tr(namedArgs: {'name': item.name}),
            ),
            persist: false,
            action: SnackBarAction(
              label: 'common.undo'.tr(),
              onPressed: () => _restoreItem(item.id, textItem),
            ),
          ),
        );
      });

  Future<void> _restoreItem(String id, ShoppingTextItem? textItem) =>
      _changeItem(id, () async {
        try {
          if (textItem != null) {
            await _collectionService.updateTextItem(
              _currentCollection.id,
              id,
              textItem,
            );
          } else {
            await _collectionService.addProductToCollection(
              _currentCollection.id,
              id,
            );
          }
          if (mounted) await _refreshCollectionAndProducts();
        } catch (_) {
          _showMessage('product.saveError'.tr());
        }
      });

  Future<void> _adjustQuantity(Product product, int delta) =>
      _changeItem(product.id, () async {
        try {
          final textItem = _currentCollection.textItems[product.id];
          if (textItem != null) {
            await _collectionService.updateTextItem(
              _currentCollection.id,
              product.id,
              textItem.copyWith(quantity: textItem.quantity + delta),
            );
            if (mounted) await _refreshCollectionAndProducts();
            return;
          }
          // The row may be stale, so the change applies to the stored product.
          final stored = await _productService.getProductById(product.id);
          if (stored == null) throw StateError('The product is unavailable.');
          await _productService.updateProduct(stored.adjustQuantity(delta));
          if (mounted) await _refreshCollectionAndProducts();
        } catch (_) {
          _showMessage('product.saveError'.tr());
        }
      });

  Future<bool> _addTextItems(List<ParsedShoppingItem> items) async {
    try {
      await _collectionService.addTextItems(_currentCollection.id, [
        for (final item in items) (name: item.name, quantity: item.quantity),
      ]);
    } catch (e, stack) {
      _showMessage(
        getIt<UserErrors>().message(e, 'collection.saveError'.tr(), stack),
      );
      return false;
    }
    // The items are saved, so a failed refresh must not offer them again.
    try {
      if (mounted) await _refreshCollectionAndProducts();
      if (mounted) widget.onChanged?.call(_currentCollection);
    } catch (_) {
      _showMessage('collection.errorLoadingProducts'.tr());
    }
    return true;
  }

  Future<void> _renameTextItem(String id) async {
    final item = _currentCollection.textItems[id];
    if (item == null) return;
    final name = await RenameTextItemDialog.show(context, item.name);
    if (name == null || !mounted) return;
    await _changeItem(id, () async {
      try {
        await _collectionService.updateTextItem(
          _currentCollection.id,
          id,
          item.copyWith(name: name),
        );
        if (mounted) await _refreshCollectionAndProducts();
      } catch (_) {
        _showMessage('collection.saveError'.tr());
      }
    });
  }

  Future<void> _deleteTextItem(String id) => _changeItem(id, () async {
    await _collectionService.removeTextItem(_currentCollection.id, id);
    await _clearTick(id);
    if (mounted) await _refreshCollectionAndProducts();
  });

  Future<void> _editProduct(Product product) async {
    final result = await ProductFormView.show(context, product: product);
    if (result == true && mounted) await _refreshCollectionAndProducts();
  }

  Future<void> _moveProduct(Product product) async {
    final userId = _currentCollection.userId;
    final inventories = await _collectionService.getCollectionsForUser(
      userId,
      type: CollectionType.inventory,
    );
    if (!mounted || inventories.isEmpty) return;
    final destination = await showDialog<Collection>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('collection.moveDestination'.tr()),
        children: [
          for (final inventory in inventories)
            if (inventory.id != _currentCollection.id)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, inventory),
                child: Text(inventory.name),
              ),
        ],
      ),
    );
    if (destination == null || !mounted) return;
    await _changeItem(product.id, () async {
      try {
        await _collectionService.moveProduct(
          _currentCollection.id,
          destination.id,
          product.id,
          onRejected: () => unawaited(_reportRejectedMove()),
        );
      } catch (_) {
        _showMessage('collection.moveError'.tr());
        return;
      }
      await _clearTick(product.id);
      if (mounted) await _refreshCollectionAndProducts();
    });
  }

  /// The server's rejection rolls the move back, so the list is reloaded.
  Future<void> _reportRejectedMove() async {
    _showMessage('collection.moveError'.tr());
    try {
      if (mounted) await _refreshCollectionAndProducts();
    } catch (_) {
      _showMessage('collection.errorLoadingProducts'.tr());
    }
  }

  Future<void> _duplicateProduct(Product product) async {
    final userId = _currentCollection.userId;
    final inventories = await _collectionService.getCollectionsForUser(
      userId,
      type: CollectionType.inventory,
    );
    if (!mounted || inventories.isEmpty) return;
    final destination = inventories.firstWhere(
      (item) => item.id != _currentCollection.id,
      orElse: () => inventories.first,
    );
    await _changeItem(product.id, () async {
      try {
        await _createInCollection(product.copyWith(id: ''), destination.id);
      } catch (_) {
        _showMessage('collection.duplicateError'.tr());
        return;
      }
      _showMessage('product.barcodeCreated'.tr());
    });
  }

  /// Saves [draft] as a new product in [collectionId]. It is deleted again if
  /// it cannot be added, so a retry leaves no stray copy.
  Future<void> _createInCollection(Product draft, String collectionId) async {
    final saved = await _productService.createProduct(draft);
    try {
      await _collectionService.addProductToCollection(collectionId, saved.id);
    } catch (_) {
      await _productService.deleteProduct(saved.id);
      rethrow;
    }
  }

  Future<void> _deleteProduct(Product product) =>
      _changeItem(product.id, () async {
        await _productService.deleteProduct(product.id);
        await _clearTick(product.id);
        if (mounted) await _refreshCollectionAndProducts();
      });

  Future<void> _scanReceipt() async {
    final ingested = await Navigator.of(context, rootNavigator: true)
        .push<bool>(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (context) => ReceiptScanView(
              userId: _currentCollection.userId,
              // Receipt items land in an inventory, so the scanner reports
              // them here, even when it was closed while saving them.
              onIngested: (products) =>
                  unawaited(_recordPurchases(products, PurchaseSource.receipt)),
            ),
          ),
        );
    if (ingested == true && mounted) await _refreshCollectionAndProducts();
  }

  Future<void> _reAddPurchase(Map<String, dynamic> entry) async {
    final productId = entry['productId'] as String?;
    if (productId == null || productId.isEmpty) return;
    if (productId.startsWith(ShoppingTextItem.idPrefix)) {
      await _changeItem(productId, () async {
        await _addTextItems([
          ParsedShoppingItem(
            name: entry['name']?.toString() ?? '',
            quantity: (entry['quantity'] as num?)?.toInt() ?? 1,
          ),
        ]);
      });
      return;
    }
    await _changeItem(productId, () async {
      try {
        // The rules deny a direct read of a deleted product, so it is looked
        // up in the user's products.
        final products = await _productService.getProducts(
          _currentCollection.userId,
          forceRefresh: true,
        );
        final existing = products
            .where((product) => product.id == productId)
            .firstOrNull;
        if (existing != null) {
          final stocked = await _collectionService.getInventoriesByProductId(
            _currentCollection.userId,
            productId,
          );
          if (stocked.isEmpty) {
            await _collectionService.addProductToCollection(
              _currentCollection.id,
              productId,
            );
          } else {
            // The product is stock now, so the list gets its own copy.
            await _createInCollection(
              existing.copyWith(
                id: '',
                expiries: const [],
                nonExpiringQuantity: (entry['quantity'] as num?)?.toInt() ?? 1,
              ),
              _currentCollection.id,
            );
          }
        } else {
          final name = entry['name']?.toString() ?? '';
          final quantity = (entry['quantity'] as num?)?.toInt() ?? 1;
          if (!mounted || !await _confirmRecreate(name, quantity)) return;
          await _createInCollection(
            Product(
              id: '',
              name: name,
              description: '',
              userId: _currentCollection.userId,
              nonExpiringQuantity: quantity,
            ),
            _currentCollection.id,
          );
        }
        if (mounted) await _refreshCollectionAndProducts();
      } catch (_) {
        _showMessage('common.somethingWentWrong'.tr());
      }
    });
  }

  Future<void> _setMoveImmediately(bool value) async {
    try {
      await _preferences.setMoveBoughtImmediately(value);
    } catch (_) {
      _showMessage('settings.behavior.syncError'.tr());
    }
  }

  Future<bool> _confirmRecreate(String name, int quantity) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('collection.recreateTitle'.tr()),
        content: Text(
          'collection.recreateMessage'.tr(
            namedArgs: {'name': name, 'quantity': '$quantity'},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('common.create'.tr()),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return RetryScaffold(
      errorMessage: 'collection.errorLoadingProducts'.tr(),
      onRefresh: _refreshCollectionAndProducts,
      fetchOnInit: true,
      isBodyScrollable: true,
      floatingActionButton: AddProductQuickActions(
        productAdd: getIt<ProductAddHelper>(),
        quickImport: getIt<QuickImportShopping>(),
        camera: getIt<CameraCapability>(),
        collectionId: _currentCollection.id,
        isShoppingList: _isShoppingList,
        onScanReceipt: _isShoppingList ? _scanReceipt : null,
        onChanged: _reloadAndNotify,
        child: FloatingActionButton(
          heroTag: 'collection_detail_fab_${_currentCollection.id}',
          tooltip: 'product.add'.tr(),
          onPressed: _openAddProducts,
          child: const Icon(Icons.add),
        ),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([_query, _preferences, _selection]),
        builder: (context, _) => _buildCollection(context),
      ),
    );
  }

  /// Embedded views and windows with breadcrumbs need no back button.
  bool _hasBackButton(BuildContext context) =>
      widget.onChanged == null &&
      !AppBreadcrumbs.handlesBack(context) &&
      (ModalRoute.of(context)?.impliesAppBarDismissal ?? false);

  Widget _buildCollection(BuildContext context) {
    final items = _items;
    final products = _query.query.apply(
      items,
      now: DateTime.now(),
      expiringSoonDays: _preferences.expiringSoonDays,
    );
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (_selection.isActive)
          PinnedHeaderSliver(
            child: SelectionBar(
              selection: _selection,
              items: products,
              expiringSoonDays: _preferences.expiringSoonDays,
              byStatus: !_isShoppingList,
              // Free-text items exist only on their shopping list.
              onMove:
                  !_selection.among(products.map((p) => p.id)).any(_isTextItem)
                  ? () => _changeSelected(products, move: true)
                  : null,
              onDelete: () => _changeSelected(products, move: false),
            ),
          ),
        SliverContentConstraint(
          slivers: [
            SliverToBoxAdapter(
              child: CollectionHeader(
                collection: _currentCollection,
                productCount: products.length,
                startEditing: widget.startEditingTitle,
                trailing: ListSortMenu(
                  state: _query,
                  showExpiry: !_isShoppingList,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
                onRename: _renameCollection,
                onDelete: _deleting ? null : _deleteCollection,
                onBack: _hasBackButton(context)
                    ? () => Navigator.of(context).maybePop()
                    : null,
              ),
            ),
            SliverToBoxAdapter(
              child: _isShoppingList
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _openQuickImport,
                            icon: const Icon(Icons.playlist_add),
                            label: Text('collection.quickImport.action'.tr()),
                          ),
                          if (_items.any((i) => _checkedIds.contains(i.id)))
                            FilledButton.icon(
                              onPressed: _finishing ? null : _finishShopping,
                              icon: const Icon(Icons.done_all),
                              label: Text('shopping.done'.tr()),
                            ),
                          if (FeatureModuleScope.isEnabled(
                            context,
                            FeatureModuleIds.receiptScan,
                          ))
                            FilledButton.icon(
                              onPressed: _scanReceipt,
                              icon: Icon(
                                _canScan
                                    ? Icons.receipt_long
                                    : Icons.receipt_long_outlined,
                              ),
                              label: Text('collection.scanReceipt'.tr()),
                            ),
                        ],
                      ),
                    )
                  : Align(
                      alignment: Alignment.centerRight,
                      child: ViewModeToggle(
                        viewMode: _query.viewMode,
                        onModeChanged: (mode) =>
                            _query.update(() => _query.viewMode = mode),
                      ),
                    ),
            ),
            if (_isShoppingList)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: AddTextItemField(onAdd: _addTextItems),
                ),
              ),
            if (_isShoppingList)
              SliverToBoxAdapter(
                child: SwitchListTile(
                  title: Text('shopping.moveImmediately'.tr()),
                  value: _preferences.moveBoughtImmediately,
                  onChanged: _setMoveImmediately,
                ),
              ),
            SliverToBoxAdapter(
              child: ListQueryControls(
                state: _query,
                products: items,
                showExpiryFilters: !_isShoppingList,
              ),
            ),
            if (products.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.only(
                  bottom: Material3Config.spacing16,
                ),
                sliver: SliverList.builder(
                  itemCount: products.length,
                  itemBuilder: (context, index) {
                    final product = products[index];
                    void open() => _navigateToProductDetail(product);
                    Widget selectable(Widget card) => SelectableItem(
                      key: ValueKey(product.id),
                      label: product.name,
                      selected: _selection.contains(product.id),
                      onToggle: () => _selection.toggle(product.id),
                      child: card,
                    );
                    void select() => _selection.select([product.id]);
                    if (_isShoppingList) {
                      final isText = _isTextItem(product.id);
                      final busy =
                          _finishing || _busyProductIds.contains(product.id);
                      final itemCard = ShoppingListItemCard(
                        onSelect: select,
                        product: product,
                        bought: _checkedIds.contains(product.id),
                        busy: busy,
                        onBoughtChanged: (value) =>
                            _onBoughtChanged(product, value ?? false),
                        onIncrease: () => _adjustQuantity(product, 1),
                        onDecrease: () => product.quantity <= 1
                            ? _removeFromList(product)
                            : _adjustQuantity(product, -1),
                        onTap: isText
                            ? () => _renameTextItem(product.id)
                            : open,
                        onEdit: isText
                            ? () => _renameTextItem(product.id)
                            : () => _editProduct(product),
                        onMove: isText ? null : () => _moveProduct(product),
                        onDuplicate: isText
                            ? null
                            : () => _duplicateProduct(product),
                        onDelete: isText
                            ? () => _deleteTextItem(product.id)
                            : () => _deleteProduct(product),
                      );
                      if (_selection.isActive) return selectable(itemCard);
                      return SwipeToRemove(
                        key: ValueKey(product.id),
                        enabled: !busy,
                        onRemove: () =>
                            unawaited(_removeFromList(product, swiped: true)),
                        child: itemCard,
                      );
                    }
                    final card = switch (_query.viewMode) {
                      ProductViewMode.compact => ProductCardCompact(
                        product: product,
                        onTap: open,
                      ),
                      ProductViewMode.normal => ProductCardNormal(
                        product: product,
                        onTap: open,
                      ),
                      ProductViewMode.details => ProductCardDetails(
                        product: product,
                        onTap: open,
                      ),
                    };
                    if (_selection.isActive) return selectable(card);
                    return StockActionGestures(
                      onSelect: select,
                      actions: StockActions(
                        getIt<ProductService>(),
                        getIt<UserErrors>(),
                      ),
                      product: product,
                      onChanged: () {
                        if (mounted) unawaited(_reloadAndNotify());
                      },
                      child: card,
                    );
                  },
                ),
              ),
          ],
        ),
        // One line, so an empty list does not push the history out of sight.
        if (items.isEmpty && _isShoppingList)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('collection.noProducts'.tr()),
                  OutlinedButton.icon(
                    onPressed: _openAddProducts,
                    icon: const Icon(Icons.add),
                    label: Text('product.select'.tr()),
                  ),
                ],
              ),
            ),
          ),
        if (_isShoppingList && _purchaseHistory.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'collection.purchaseHistory'.tr(),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final entry in _purchaseHistory.take(10))
                    ListTile(
                      dense: true,
                      title: Text(entry['name']?.toString() ?? ''),
                      subtitle: Text(_purchaseSummary(context, entry)),
                      trailing: TextButton(
                        onPressed: () => _reAddPurchase(entry),
                        child: Text('collection.reAdd'.tr()),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (!_isShoppingList &&
            _currentCollection.productIds.length <= 3 &&
            FeatureModuleScope.isEnabled(
              context,
              FeatureModuleIds.expiryTracking,
            ))
          SliverToBoxAdapter(
            child: TextButton(
              onPressed: () async {
                final changed = await getIt<ProductAddHelper>()
                    .startExpiryFirstFlow(
                      context,
                      collectionId: _currentCollection.id,
                    );
                if (mounted && changed == true) await _reloadAndNotify();
              },
              child: Text('batchExpiry.registerOwned'.tr()),
            ),
          ),
        // Keeps the floating button clear of the last rows.
        if (products.isNotEmpty)
          const SliverToBoxAdapter(
            child: SizedBox(height: Material3Config.fabClearance),
          ),
        if (products.isEmpty && !(items.isEmpty && _isShoppingList))
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateWidget(
              icon: Icons.inventory_2_outlined,
              title: items.isEmpty
                  ? 'collection.noProducts'.tr()
                  : 'listQuery.noMatches'.tr(),
            ),
          ),
        // Keeps the floating button clear of the compact empty line.
        if (items.isEmpty && _isShoppingList)
          const SliverToBoxAdapter(
            child: SizedBox(height: Material3Config.fabClearance),
          ),
      ],
    );
  }

  Future<void> _changeSelected(
    List<Product> shown, {
    required bool move,
  }) async {
    final ids = _selection.among(shown.map((item) => item.id));
    final textIds = ids.where(_isTextItem).toSet();
    final actions = BulkActions(
      getIt<BulkItemsService>(),
      _collectionService,
      getIt<UserErrors>(),
    );
    Future<void> reload() async {
      try {
        if (mounted) await _reloadAndNotify();
      } catch (_) {
        _showMessage('collection.errorLoadingProducts'.tr());
      }
    }

    final bool done;
    if (move) {
      // A second tap must not open another destination dialog.
      if (_moving) return;
      _moving = true;
      try {
        done = await actions.move(
          context,
          userId: _currentCollection.userId,
          productIds: ids,
          fromId: _currentCollection.id,
          onStart: _selection.clear,
          onChanged: () => unawaited(reload()),
        );
      } finally {
        _moving = false;
      }
    } else {
      done = await actions.delete(
        context,
        userId: _currentCollection.userId,
        productIds: ids.difference(textIds),
        listId: _currentCollection.id,
        textItemIds: textIds,
        onStart: _selection.clear,
        onChanged: () => unawaited(reload()),
      );
    }
    if (!done) return;
    for (final id in ids) {
      await _clearTick(id);
    }
  }

  String _purchaseSummary(BuildContext context, Map<String, dynamic> entry) {
    final source = entry['source'] == PurchaseSource.receipt.name
        ? 'collection.purchaseSourceReceipt'.tr()
        : 'collection.purchaseSourceManual'.tr();
    final purchasedAt = DateTime.tryParse('${entry['purchasedAt']}');
    return [
      '${entry['quantity']}',
      source,
      if (purchasedAt != null)
        DateFormat.yMMMd(
          context.locale.toString(),
        ).add_Hm().format(purchasedAt),
    ].join(' · ');
  }

  Future<void> _navigateToProductDetail(Product product) async {
    final result = await PageTrail.push<bool>(
      context,
      label: product.name,
      builder: (context) => ProductDetailView(product: product),
    );
    if (result == true && mounted) {
      await _refreshCollectionAndProducts();
      if (mounted) widget.onChanged?.call(_currentCollection);
    }
  }
}
