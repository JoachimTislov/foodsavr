import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:logger/logger.dart';

import '../models/product_model.dart';
import '../models/stocked_product.dart';
import '../models/shopping_text_item.dart';
import '../contracts/contracts.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../domains/shopping_lists/api.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../service_locator.dart';
import '../services/bought_items_service.dart';
import '../services/owned_stock.dart';
import '../services/camera_capability.dart';
import '../services/feature_module_registry.dart';
import '../services/pending_purchase_removal_reconciler.dart';
import '../services/purchase_history_service.dart';
import '../utils/product_add_helper.dart';
import '../utils/registration_mirror.dart';
import '../utils/shopping_list_parser.dart';
import '../utils/user_error.dart';
import '../widgets/collection/add_text_item_field.dart';
import '../widgets/common/action_dock.dart';
import '../widgets/collection/quick_import_shopping_dialog.dart';
import '../widgets/collection/rename_text_item_dialog.dart';
import '../widgets/collection/shopping_list_item_card.dart';
import '../widgets/collection/swipe_to_remove.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/inventory/list_query_controls.dart';
import '../widgets/inventory/selectable_item.dart';
import '../widgets/product/add_product_quick_actions.dart';
import 'add_product_to_collection_view.dart';
import 'collection_detail_base.dart';
import 'receipt_scan_view.dart';

/// The shopping-list detail screen: the items to buy, their check-off state,
/// the quick import and the purchase history.
class ShoppingListDetailView extends CollectionDetailScaffold {
  const ShoppingListDetailView({
    super.key,
    required super.collection,
    super.onChanged,
    super.startEditingTitle,
  });

  @override
  State<ShoppingListDetailView> createState() => _ShoppingListDetailViewState();
}

class _ShoppingListDetailViewState
    extends CollectionDetailState<ShoppingListDetailView> {
  /// The receipt scan action stays hidden where the platform cannot scan
  /// receipts (#1251).
  bool _canScanReceipts = false;

  @override
  void initState() {
    super.initState();
    getIt<CameraCapability>().canScanReceipts().then((canScan) {
      if (mounted) setState(() => _canScanReceipts = canScan);
    });
  }

  late final PurchaseHistoryService _history = getIt<PurchaseHistoryService>();
  late final BoughtItemsService _boughtItems = getIt<BoughtItemsService>();
  late final CatalogApi? _catalog = getIt.isRegistered<CatalogApi>()
      ? getIt<CatalogApi>()
      : null;
  late final InventoryApi? _inventory = getIt.isRegistered<InventoryApi>()
      ? getIt<InventoryApi>()
      : null;
  late final OwnedStock? _ownedStock = getIt.isRegistered<OwnedStock>()
      ? getIt<OwnedStock>()
      : null;
  late final UserErrors? _errors = getIt.isRegistered<UserErrors>()
      ? getIt<UserErrors>()
      : null;
  late final Logger? _logger = getIt.isRegistered<Logger>()
      ? getIt<Logger>()
      : null;
  late final PendingPurchaseRemovalReconciler? _pendingRemovals =
      getIt.isRegistered<PendingPurchaseRemovalReconciler>()
      ? getIt<PendingPurchaseRemovalReconciler>()
      : null;
  List<Map<String, dynamic>> _purchaseHistory = const [];

  /// The paused-inventory outbox during the cutover (#712, D8): resolved
  /// only while the shopping-lists domain's plugin is registered, so the
  /// legacy view — and its tests — work without it.
  late final PendingOutboxApi? pendingOutbox =
      getIt.isRegistered<PendingOutboxApi>() ? getIt<PendingOutboxApi>() : null;

  /// The runtime domain modes; active unless told otherwise.
  late final DomainLifecycle? domainLifecycle =
      getIt.isRegistered<DomainLifecycle>() ? getIt<DomainLifecycle>() : null;

  /// How many of the owner's buys sit queued in the paused-inventory outbox.
  int _pendingBuys = 0;

  bool get _inventoryPaused => domainLifecycle?.isPaused('inventory') ?? false;

  bool get _inventoryActive =>
      domainLifecycle == null || domainLifecycle!.isActive('inventory');

  bool get _shoppingOn =>
      FeatureModuleScope.isEnabled(context, FeatureModuleIds.shoppingLists);

  /// Items ticked off and waiting for "Done shopping".
  Set<String> _checkedIds = {};

  /// Manual moves that the Undo snackbar can still reverse.
  final Map<String, ManualInventoryMove> _manualMoves = {};

  /// Counts tick changes and unsaved ones, so a reload cannot undo them.
  int _tickChanges = 0;
  int _savingTicks = 0;
  bool _finishing = false;

  @override
  Future<void> afterContentsLoaded() async {
    try {
      await _pendingRemovals?.reconcile();
    } on Object {
      // Fail-soft: the list still loads; offline sync retries.
    }
    await _loadPurchaseHistory();
    await _loadPendingBuys();
    final changes = _tickChanges;
    final saving = _savingTicks > 0;
    final checked = await _history.loadChecked(currentCollection.id);
    if (!mounted || saving || changes != _tickChanges) return;
    setState(() => _checkedIds = checked);
  }

  /// Counts the owner's queued buys, so the indicator tracks the outbox on
  /// every reload; a read failure keeps whatever was last shown.
  Future<void> _loadPendingBuys() async {
    final outbox = pendingOutbox;
    if (outbox == null) return;
    try {
      final pending = await outbox.listPending(
        OwnerId(currentCollection.userId),
      );
      if (mounted) setState(() => _pendingBuys = pending.length);
    } on Object {
      // Reads never pause; a transient failure keeps the last count.
    }
  }

  /// Replays the queued buys now that inventory accepts writes again (D8).
  Future<void> _replayPendingBuys() async {
    final outbox = pendingOutbox;
    if (outbox == null) return;
    try {
      final replayed = await outbox.replayPending(
        OwnerId(currentCollection.userId),
      );
      if (!mounted) return;
      showMessage(
        'shopping.pending.replayed'.tr(namedArgs: {'count': '$replayed'}),
      );
      await refreshCollectionAndProducts();
    } on Object {
      if (mounted) showMessage('shopping.pending.replayError'.tr());
    }
  }

  @override
  Future<bool?> openAddProducts() async {
    final result = await AddProductToCollectionView.show(
      context,
      currentCollection.id,
    );
    if (!mounted) return result;
    if (result == true) {
      await refreshCollectionAndProducts();
      if (mounted) widget.onChanged?.call(currentCollection);
    }
    return result;
  }

  @override
  Widget buildFab(BuildContext context) => AddProductQuickActions(
    productAdd: getIt<ProductAddHelper>(),
    quickImport: getIt<QuickImportShopping>(),
    camera: getIt<CameraCapability>(),
    collectionId: currentCollection.id,
    isShoppingList: true,
    onScanReceipt: scanReceipt,
    onChanged: reloadAndNotify,
    child: FloatingActionButton(
      heroTag: 'collection_detail_fab_${currentCollection.id}',
      tooltip: 'product.add'.tr(),
      onPressed: openAddProducts,
      child: const Icon(Icons.add),
    ),
  );

  Future<void> _loadPurchaseHistory() async {
    final history = await _history.load(currentCollection.userId);
    if (mounted) setState(() => _purchaseHistory = history);
  }

  /// Enters selection mode, or leaves it again when it is already active.
  void _toggleSelection() {
    if (selection.isActive) {
      selection.clear();
    } else {
      selection.select(const []);
    }
  }

  Future<void> _openQuickImport() async {
    if (!_shoppingOn) return;
    final result = await getIt<QuickImportShopping>().show(
      context,
      collectionId: currentCollection.id,
    );
    if (!mounted || !_shoppingOn) return;
    if (result == true) {
      await refreshCollectionAndProducts();
      if (mounted) widget.onChanged?.call(currentCollection);
    }
  }

  Future<void> scanReceipt() async {
    final ingested = await ReceiptScanView.show(
      context,
      userId: currentCollection.userId,
      // Receipt items land in an inventory, so the scanner reports
      // them here, even when it was closed while saving them.
      onIngested: (products) =>
          unawaited(_recordPurchases(products, PurchaseSource.receipt)),
    );
    if (ingested == true && mounted) await refreshCollectionAndProducts();
  }

  /// A history failure is reported on its own: the purchase already happened,
  /// so it must not be repeated.
  /// Returns the newest saved entry, or null when nothing was saved.
  Future<Map<String, dynamic>?> _recordPurchases(
    List<Product> bought,
    PurchaseSource source, {
    Map<String, int> quantities = const {},
  }) async {
    if (bought.isEmpty) return null;
    try {
      final history = await _history.record(
        currentCollection.userId,
        bought,
        source,
        quantities: quantities,
      );
      if (mounted) setState(() => _purchaseHistory = history);
      return history.first;
    } catch (_) {
      showMessage('collection.purchaseHistoryError'.tr());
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
          currentCollection.userId,
          entry,
        );
        if (mounted) setState(() => _purchaseHistory = history);
      }
      showMessage('product.saveError'.tr());
      if (mounted) await refreshCollectionAndProducts();
    } catch (_) {
      showMessage('collection.purchaseHistoryError'.tr());
    }
  }

  Future<void> _setChecked(String id, bool checked) async {
    if (!_shoppingOn) return;
    final next = {..._checkedIds};
    checked ? next.add(id) : next.remove(id);
    _checkedIds = next;
    _tickChanges++;
    _savingTicks++;
    if (mounted) setState(() {});
    try {
      await _history.saveChecked(currentCollection.id, _checkedIds);
    } catch (_) {
      showMessage('common.somethingWentWrong'.tr());
    } finally {
      _savingTicks--;
    }
  }

  @override
  Future<void> clearTick(String id) async {
    if (_checkedIds.contains(id)) await _setChecked(id, false);
  }

  /// The inventory bought items go to; null, after telling the user, when
  /// there is none.
  Future<String?> _targetInventory() async {
    final id = await collectionPreferences.resolveDefaultInventoryId(
      userId: currentCollection.userId,
    );
    if (id == null) showMessage('shopping.noInventory'.tr());
    return id;
  }

  Future<void> _onBoughtChanged(StockedProduct product, bool bought) async {
    if (!_shoppingOn) return;
    // Unticking never moves, also an item ticked before the preference changed.
    if (!bought || !collectionPreferences.moveBoughtImmediately) {
      return _setChecked(product.id, bought);
    }
    final inventoryId = await _targetInventory();
    if (inventoryId == null || !mounted) return;
    await _markBought(product, inventoryId);
    if (mounted) widget.onChanged?.call(currentCollection);
  }

  Future<void> _finishShopping() async {
    if (!_shoppingOn) return;
    setState(() => _finishing = true);
    try {
      final inventoryId = await _targetInventory();
      if (inventoryId == null) return;
      // Free-text entries are reminders, not stock; only products move.
      final checked = [
        for (final item in items)
          if (!isTextItem(item.id) && _checkedIds.contains(item.id)) item,
      ];
      final failures = <String>[];
      for (final item in checked) {
        if (!mounted) return;
        final moved = await _markBought(item, inventoryId, reportError: false);
        if (!moved) failures.add(item.name);
      }
      if (mounted && failures.isNotEmpty) {
        final moved = checked.length - failures.length;
        showMessage(
          '$moved of ${checked.length} moved. Still on the list: '
          '${failures.join(', ')}.',
        );
      }
      if (mounted) widget.onChanged?.call(currentCollection);
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  /// Moves one checked product to the inventory. Returns whether the move
  /// succeeded; [reportError] shows the per-item snackbar on failure, which
  /// the bulk finish path suppresses in favour of its own summary.
  Future<bool> _markBought(
    StockedProduct product,
    String inventoryId, {
    bool reportError = true,
  }) async {
    if (!_shoppingOn) return false;
    var succeeded = false;
    await changeItem(product.id, () async {
      final purchase = Completer<Map<String, dynamic>?>();
      ManualInventoryMove? move;
      try {
        move = await _boughtItems.moveToInventory(
          list: currentCollection,
          inventoryId: inventoryId,
          item: product.product,
          onRejected: () => unawaited(_withdrawPurchase(purchase.future)),
        );
      } catch (e, stack) {
        if (reportError) {
          showMessage(
            getIt<UserErrors>().message(e, 'shopping.moveError'.tr(), stack),
          );
        }
        return;
      }
      succeeded = true;
      // The row goes at once, so a failed refresh cannot offer it again.
      _dropRow(product.id);
      await clearTick(product.id);
      final entry = await _recordPurchases(
        [product.product],
        PurchaseSource.manual,
        quantities: {product.id: product.quantity},
      );
      // Persist before completing [purchase], so a waiting onRejected
      // withdraws an entry that is already on disk if it races us.
      if (entry != null) {
        await _history.trackPendingRemoval(
          PendingPurchaseRemoval(
            userId: currentCollection.userId,
            collectionId: currentCollection.id,
            productId: product.id,
            entry: entry,
          ),
        );
      }
      purchase.complete(entry);
      // A failed reload must not stop the remaining moves.
      try {
        if (mounted) await refreshCollectionAndProducts();
      } catch (_) {
        showMessage('collection.errorLoadingProducts'.tr());
      }
      if (move != null) _manualMoves[product.id] = move;
      if (mounted && succeeded && entry != null && reportError) {
        _showManualPurchaseUndo(product, entry);
      }
    });
    return succeeded;
  }

  void _showManualPurchaseUndo(
    StockedProduct product,
    Map<String, dynamic> entry,
  ) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'collection.itemRemoved'.tr(namedArgs: {'name': product.name}),
        ),
        persist: false,
        action: SnackBarAction(
          label: 'common.undo'.tr(),
          onPressed: () => unawaited(_undoManualPurchase(product, entry)),
        ),
      ),
    );
  }

  Future<void> _undoManualPurchase(
    StockedProduct product,
    Map<String, dynamic> entry,
  ) async {
    if (!_shoppingOn) return;
    if (entry['source'] != PurchaseSource.manual.name) return;
    final move = _manualMoves[product.id];
    if (move == null) return;
    await changeItem(product.id, () async {
      try {
        await _boughtItems.undoManualMove(move);
        _manualMoves.remove(product.id);
        final history = await _history.withdraw(
          currentCollection.userId,
          entry,
        );
        if (mounted) setState(() => _purchaseHistory = history);
        if (mounted) await refreshCollectionAndProducts();
        if (mounted) widget.onChanged?.call(currentCollection);
      } catch (e, stack) {
        showMessage(
          getIt<UserErrors>().message(e, 'shopping.moveError'.tr(), stack),
        );
      }
    });
  }

  void _dropRow(String id) {
    if (!mounted) return;
    setState(() {
      products = [
        for (final item in products)
          if (item.id != id) item,
      ];
      currentCollection = currentCollection.copyWith(
        textItems: {...currentCollection.textItems}..remove(id),
      );
    });
  }

  /// Takes an item, swiped away or counted down to zero, off the list without
  /// recording a purchase. A product itself is kept, and Undo puts the item
  /// back. [swiped] drops the row before the removal is saved.
  Future<void> _removeFromList(StockedProduct item, {bool swiped = false}) {
    if (!_shoppingOn) return Future<void>.value();
    return changeItem(item.id, () async {
      final listId = currentCollection.id;
      final textItem = currentCollection.textItems[item.id];
      // A dismissed row must leave the tree at once.
      if (swiped) _dropRow(item.id);
      var listOwned = const <InventoryEntry>[];
      try {
        if (textItem != null) {
          await collectionService.removeTextItem(listId, item.id);
        } else {
          listOwned = await _takeListOwnedEntries(item.id, listId);
          await collectionService.removeProductFromCollection(listId, item.id);
        }
        if (mounted) await refreshCollectionAndProducts();
      } catch (_) {
        await _restoreListOwnedEntries(listOwned);
        showMessage('product.saveError'.tr());
        if (swiped && mounted) await refreshCollectionAndProducts();
        return;
      }
      await clearTick(item.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'collection.itemRemoved'.tr(namedArgs: {'name': item.name}),
          ),
          persist: false,
          action: SnackBarAction(
            label: 'common.undo'.tr(),
            onPressed: () => _restoreItem(item.id, textItem, listOwned),
          ),
        ),
      );
    });
  }

  /// Inventory entries kept on this shopping list for [productId].
  ///
  /// `OwnedStock.heldIn` still projects those entries after the product
  /// leaves `collection.productIds`, so a delete-icon removal has to clear
  /// them. Stock in other locations stays.
  Future<List<InventoryEntry>> _takeListOwnedEntries(
    String productId,
    String listId,
  ) async {
    final entriesApi = inventoryEntries;
    if (entriesApi == null) return const [];
    final owner = OwnerId(currentCollection.userId);
    final owned = [
      for (final entry in await entriesApi.listEntries(owner))
        if (entry.locationId == listId &&
            (entry.product.productId.value == productId ||
                entry.legacyProductId == productId))
          entry,
    ];
    for (final entry in owned) {
      await entriesApi.deleteEntry(owner, entry.id);
    }
    _ownedStock?.invalidateCache(currentCollection.userId);
    return owned;
  }

  Future<void> _restoreListOwnedEntries(List<InventoryEntry> entries) async {
    final entriesApi = inventoryEntries;
    if (entriesApi == null || entries.isEmpty) return;
    for (final entry in entries) {
      await entriesApi.restoreEntry(entry);
    }
    _ownedStock?.invalidateCache(currentCollection.userId);
    _ownedStock?.forgetRemoved(
      currentCollection.userId,
      entryIds: [for (final entry in entries) entry.id.value],
    );
  }

  Future<void> _restoreItem(
    String id,
    ShoppingTextItem? textItem, [
    List<InventoryEntry> listOwned = const [],
  ]) {
    if (!_shoppingOn) return Future<void>.value();
    return changeItem(id, () async {
      try {
        if (textItem != null) {
          await collectionService.updateTextItem(
            currentCollection.id,
            id,
            textItem,
          );
        } else {
          await _restoreListOwnedEntries(listOwned);
          await collectionService.addProductToCollection(
            currentCollection.id,
            id,
          );
        }
        if (mounted) await refreshCollectionAndProducts();
      } catch (_) {
        showMessage('product.saveError'.tr());
      }
    });
  }

  Future<CatalogEntry?> _findPersonalCatalogEntry(
    String userId,
    String productId,
  ) => _catalog?.getPersonal(OwnerId(userId), productId) ?? Future.value(null);

  Future<Product?> _lookupStoredProduct(String productId) async {
    final catalogEntry = await _findPersonalCatalogEntry(
      currentCollection.userId,
      productId,
    );
    if (catalogEntry != null) {
      return productFromCatalogEntry(catalogEntry, currentCollection.userId);
    }
    return productService.getProductById(productId);
  }

  String _reportError(Object error, StackTrace stack, String fallback) {
    final errors = _errors;
    if (errors != null) return errors.message(error, fallback, stack);
    _logger?.e(
      'Shopping list action failed in ${currentCollection.id}',
      error: error,
      stackTrace: stack,
    );
    return fallback;
  }

  Future<void> _adjustQuantity(StockedProduct product, int delta) {
    if (!_shoppingOn) return Future<void>.value();
    return changeItem(product.id, () async {
      try {
        final textItem = currentCollection.textItems[product.id];
        if (textItem != null) {
          await collectionService.updateTextItem(
            currentCollection.id,
            product.id,
            textItem.copyWith(quantity: textItem.quantity + delta),
          );
          if (mounted) await refreshCollectionAndProducts();
          return;
        }
        // The row may be stale, so the change applies to the stored product.
        final stored = await _lookupStoredProduct(product.id);
        if (stored == null) throw StateError('The product is unavailable.');
        final inventory = _inventory;
        if (inventory == null) {
          throw StateError('Inventory is unavailable.');
        }
        final owner = OwnerId(stored.userId);
        final now = DateTime.now();
        if (delta > 0) {
          await inventory.applyStock(
            AddStockCommand(
              operationId: OperationId(
                'list-${product.id}-${now.microsecondsSinceEpoch}',
              ),
              ownerId: owner,
              lines: [
                StockLine(product: stored.snapshot, quantity: delta.toDouble()),
              ],
              occurredAt: now,
            ),
          );
        } else {
          await inventory.applyStock(
            ConsumeStockCommand(
              operationId: OperationId(
                'list-${product.id}-${now.microsecondsSinceEpoch}',
              ),
              ownerId: owner,
              lines: [
                StockLine(
                  product: stored.snapshot,
                  quantity: (-delta).toDouble(),
                ),
              ],
              occurredAt: now,
            ),
          );
        }
        if (mounted) await refreshCollectionAndProducts();
      } catch (e, stack) {
        showMessage(_reportError(e, stack, 'product.saveError'.tr()));
      }
    });
  }

  Future<bool> _addTextItems(List<ParsedShoppingItem> parsed) async {
    if (!_shoppingOn) return false;
    try {
      await collectionService.addTextItems(currentCollection.id, [
        for (final item in parsed) (name: item.name, quantity: item.quantity),
      ]);
    } catch (e, stack) {
      showMessage(_reportError(e, stack, 'collection.saveError'.tr()));
      return false;
    }
    // The items are saved, so a failed refresh must not offer them again.
    try {
      if (mounted) await refreshCollectionAndProducts();
      if (mounted) widget.onChanged?.call(currentCollection);
    } catch (_) {
      showMessage('collection.errorLoadingProducts'.tr());
    }
    return true;
  }

  Future<void> _renameTextItem(String id) async {
    final item = currentCollection.textItems[id];
    if (item == null) return;
    final name = await RenameTextItemDialog.show(context, item.name);
    if (name == null || !mounted || !_shoppingOn) return;
    await changeItem(id, () async {
      try {
        await collectionService.updateTextItem(
          currentCollection.id,
          id,
          item.copyWith(name: name),
        );
        if (mounted) await refreshCollectionAndProducts();
      } catch (_) {
        showMessage('collection.saveError'.tr());
      }
    });
  }

  Future<void> _deleteTextItem(String id) {
    if (!_shoppingOn) return Future<void>.value();
    return changeItem(id, () async {
      await collectionService.removeTextItem(currentCollection.id, id);
      await clearTick(id);
      if (mounted) await refreshCollectionAndProducts();
    });
  }

  Future<void> _reAddPurchase(Map<String, dynamic> entry) async {
    if (!_shoppingOn) return;
    final productId = entry['productId'] as String?;
    if (productId == null || productId.isEmpty) return;
    if (productId.startsWith(ShoppingTextItem.idPrefix)) {
      await changeItem(productId, () async {
        await _addTextItems([
          ParsedShoppingItem(
            name: entry['name']?.toString() ?? '',
            quantity: (entry['quantity'] as num?)?.toInt() ?? 1,
          ),
        ]);
      });
      return;
    }
    await changeItem(productId, () async {
      try {
        final catalogEntry = await _findPersonalCatalogEntry(
          currentCollection.userId,
          productId,
        );
        final Product? existing;
        if (catalogEntry != null) {
          existing = productFromCatalogEntry(
            catalogEntry,
            currentCollection.userId,
          );
        } else {
          // The rules deny a direct read of a deleted legacy product, so it
          // is looked up in the user's legacy products.
          final known = await productService.getProducts(
            currentCollection.userId,
            forceRefresh: true,
          );
          existing = known
              .where((product) => product.id == productId)
              .firstOrNull;
        }
        final quantity = (entry['quantity'] as num?)?.toInt() ?? 1;
        if (existing != null) {
          final stocked = await collectionService.getInventoriesByProductId(
            currentCollection.userId,
            productId,
          );
          if (stocked.isEmpty) {
            await collectionService.addProductToCollection(
              currentCollection.id,
              productId,
            );
            await _placeListUnits(existing, quantity);
          } else {
            // The product is stock now, so the list gets its own copy.
            final saved = await createInCollection(
              existing.copyWith(id: ''),
              currentCollection.id,
            );
            await _placeListUnits(saved, quantity);
          }
        } else {
          final name = entry['name']?.toString() ?? '';
          if (!mounted || !await _confirmRecreate(name, quantity)) return;
          final saved = await createInCollection(
            Product(
              id: '',
              name: name,
              description: '',
              userId: currentCollection.userId,
            ),
            currentCollection.id,
          );
          await _placeListUnits(saved, quantity);
        }
        if (mounted) await refreshCollectionAndProducts();
      } catch (e, stack) {
        showMessage(_reportError(e, stack, 'common.somethingWentWrong'.tr()));
      }
    });
  }

  /// Puts [quantity] undated units on [product] so the list row is the
  /// purchase count. Quantity stays on an inventory entry. A product that
  /// already has units is left as it is.
  Future<void> _placeListUnits(Product product, int quantity) async {
    final inventory = _inventory;
    if (quantity < 1 || inventory == null) return;
    final ownedStock = _ownedStock;
    if (ownedStock != null) {
      final rows = await ownedStock.list(product.userId);
      final current = rows.where((row) => row.id == product.id).firstOrNull;
      if (current != null && current.quantity > 0) return;
    }
    final now = DateTime.now();
    await inventory.applyStock(
      AddStockCommand(
        operationId: OperationId(
          'readd-${product.id}-${now.microsecondsSinceEpoch}',
        ),
        ownerId: OwnerId(product.userId),
        lines: [
          StockLine(product: product.snapshot, quantity: quantity.toDouble()),
        ],
        occurredAt: now,
      ),
    );
  }

  Future<void> _setMoveImmediately(bool value) async {
    try {
      await collectionPreferences.setMoveBoughtImmediately(value);
    } catch (_) {
      showMessage('settings.behavior.syncError'.tr());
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

  @override
  Widget buildDetail(BuildContext context) {
    final shown = query.query.apply(
      items,
      now: DateTime.now(),
      expiringSoonDays: collectionPreferences.expiringSoonDays,
    );
    final hasChecked = items.any((item) => _checkedIds.contains(item.id));
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (selection.isActive)
          PinnedHeaderSliver(child: buildSelectionBar(shown)),
        SliverContentConstraint(
          slivers: [
            SliverToBoxAdapter(child: buildHeader(shown)),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
                child: ActionDock.wrap(
                  edge: actionEdge,
                  actions: [
                    // The one entry point into selection mode: solid while
                    // the SelectionBar is shown, tonal otherwise.
                    if (selection.isActive)
                      FilledButton.icon(
                        onPressed: selection.clear,
                        icon: const Icon(Icons.checklist),
                        label: Text('selection.action'.tr()),
                      )
                    else
                      FilledButton.tonalIcon(
                        onPressed: _toggleSelection,
                        icon: const Icon(Icons.checklist),
                        label: Text('selection.action'.tr()),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: _openQuickImport,
                      icon: const Icon(Icons.playlist_add),
                      label: Text('collection.quickImport.action'.tr()),
                    ),
                    if (hasChecked)
                      FilledButton.icon(
                        onPressed: _finishing ? null : _finishShopping,
                        icon: const Icon(Icons.done_all),
                        label: Text('shopping.done'.tr()),
                      ),
                    if (FeatureModuleScope.isEnabled(
                          context,
                          FeatureModuleIds.receiptScan,
                        ) &&
                        _canScanReceipts)
                      FilledButton.icon(
                        onPressed: scanReceipt,
                        icon: const Icon(Icons.receipt_long),
                        label: Text('collection.scanReceipt'.tr()),
                      ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: AddTextItemField(onAdd: _addTextItems),
              ),
            ),
            if (_pendingBuys > 0)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: const Icon(Icons.schedule),
                      title: Text(
                        'shopping.pending.queued'.tr(
                          namedArgs: {'count': '$_pendingBuys'},
                        ),
                      ),
                      subtitle: _inventoryPaused
                          ? Text('shopping.pending.pausedHint'.tr())
                          : null,
                      trailing: _inventoryActive
                          ? TextButton(
                              onPressed: _replayPendingBuys,
                              child: Text('shopping.pending.replay'.tr()),
                            )
                          : null,
                    ),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: SwitchListTile(
                title: Text('shopping.moveImmediately'.tr()),
                value: collectionPreferences.moveBoughtImmediately,
                onChanged: _setMoveImmediately,
              ),
            ),
            SliverToBoxAdapter(
              child: ListQueryControls(
                state: query,
                products: items,
                showExpiryFilters: false,
              ),
            ),
            if (shown.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 16),
                sliver: SliverList.builder(
                  itemCount: shown.length,
                  itemBuilder: (context, index) {
                    final product = shown[index];
                    final isText = isTextItem(product.id);
                    final busy =
                        _finishing || busyProductIds.contains(product.id);
                    void open() => navigateToProductDetail(product);
                    final itemCard = ShoppingListItemCard(
                      product: product,
                      bought: _checkedIds.contains(product.id),
                      busy: busy,
                      showBoughtToggle: !selection.isActive,
                      onBoughtChanged: (value) =>
                          _onBoughtChanged(product, value ?? false),
                      onIncrease: () => _adjustQuantity(product, 1),
                      onDecrease: () => product.quantity <= 1
                          ? _removeFromList(product)
                          : _adjustQuantity(product, -1),
                      onTap: isText ? () => _renameTextItem(product.id) : open,
                      onEdit: isText
                          ? () => _renameTextItem(product.id)
                          : () => editProduct(product),
                      onMove: isText ? null : () => moveProduct(product),
                      onDuplicate: isText
                          ? null
                          : () => duplicateProduct(product),
                      onDelete: isText
                          ? () => _deleteTextItem(product.id)
                          : () => deleteProduct(product),
                    );
                    if (selection.isActive) {
                      return SelectableItem(
                        key: ValueKey(product.id),
                        label: product.name,
                        selected: selection.contains(product.id),
                        onToggle: () => selection.toggle(product.id),
                        child: itemCard,
                      );
                    }
                    return SwipeToRemove(
                      key: ValueKey(product.id),
                      enabled: !busy,
                      onRemove: () =>
                          unawaited(_removeFromList(product, swiped: true)),
                      child: itemCard,
                    );
                  },
                ),
              ),
            // One line, so an empty list does not push the history out of sight.
            if (items.isEmpty)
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
                        onPressed: openAddProducts,
                        icon: const Icon(Icons.add),
                        label: Text('product.select'.tr()),
                      ),
                    ],
                  ),
                ),
              ),
            if (_purchaseHistory.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'collection.purchaseHistory'.tr(),
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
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
            if (shown.isNotEmpty) buildFabClearance(),
            if (items.isEmpty) buildFabClearance(),
            if (shown.isEmpty && items.isNotEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyStateWidget(
                  icon: Icons.inventory_2_outlined,
                  title: 'listQuery.noMatches'.tr(),
                  subtitle: 'listQuery.noMatchesSubtitle'.tr(
                    namedArgs: {'count': '${items.length}'},
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
