import 'dart:async';

import 'package:injectable/injectable.dart';

import '../constants/product_categories.dart';
import '../contracts/ids.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../models/collection_model.dart';
import '../models/product_model.dart';
import '../models/shopping_text_item.dart';
import '../utils/registration_mirror.dart';
import '../utils/shelf_life.dart';
import 'collection_service.dart';
import 'feature_module_registry.dart';
import 'feature_module_resolver.dart';
import 'product_service.dart';

/// Moves bought shopping-list items into an inventory with an estimated expiry.
@lazySingleton
class BoughtItemsService {
  final CollectionService _collections;
  final ProductService _products;
  final ShelfLifeService _shelfLife;
  final InventoryEntryApi? _entries;
  final CatalogApi? _catalog;
  final FeatureModuleResolver? _modules;

  BoughtItemsService(
    this._collections,
    this._products,
    this._shelfLife, {
    InventoryEntryApi? entries,
    CatalogApi? catalog,
    FeatureModuleResolver? modules,
  }) : _entries = entries,
       _catalog = catalog,
       _modules = modules;

  /// Dating writes follow the expiry-tracking kill switch. Tests that omit
  /// the resolver keep the previous fail-open dating.
  bool get _expiryOn =>
      _modules?.isEnabled(FeatureModuleIds.expiryTracking) ?? true;

  /// Shopping-list writes follow the shopping-lists kill switch. Tests that
  /// omit the resolver keep the previous fail-open move.
  bool get _shoppingOn =>
      _modules?.isEnabled(FeatureModuleIds.shoppingLists) ?? true;

  /// Moves [item] of the shopping [list] into the inventory [inventoryId].
  /// A free-text item becomes a personal catalog entry with a dated inventory
  /// batch. Undated quantity gets the estimated expiry date, if there is one;
  /// existing dates are kept. While expiry tracking is off, new stock stays
  /// undated. A failed or rejected move leaves the item as it was.
  /// [onRejected] reports a queued move the server rejects later.
  /// Returns the snapshot a later [undoManualMove] needs, or null when
  /// shopping lists are off.
  Future<ManualInventoryMove?> moveToInventory({
    required Collection list,
    required String inventoryId,
    required Product item,
    void Function()? onRejected,
  }) async {
    if (!_shoppingOn) return null;
    final textItem = list.textItems[item.id];
    if (textItem == null) {
      final stored = await _lookupProduct(list.userId, item);
      if (stored == null) throw StateError('The product is unavailable.');
      await _dateUndated(stored);
      final moved = await _moveEntriesTo(
        stored,
        fromLocationId: list.id,
        toLocationId: inventoryId,
      );
      Future<void> undoMove() async {
        final entries = _entries;
        if (entries == null || moved.isEmpty) return;
        final owner = OwnerId(stored.userId);
        for (final entry in moved) {
          await entries.moveEntry(
            owner,
            entry.id,
            locationId: entry.locationId,
          );
        }
      }

      await _orUndo(
        () => _collections.moveProduct(
          list.id,
          inventoryId,
          item.id,
          onRejected: () => _undoRejected(undoMove, onRejected),
        ),
        undoMove,
      );
      return ManualInventoryMove(
        list: list,
        inventoryId: inventoryId,
        item: stored,
        movedEntries: moved,
      );
    }

    final category = ProductCategory.inferFromName(textItem.name);
    final Product created;
    final bool createdInCatalog;
    final catalog = _catalog;
    if (catalog != null) {
      final saved = await catalog.savePersonal(
        CatalogEntry(
          id: '',
          ownerId: OwnerId(list.userId),
          name: textItem.name,
          category: category,
        ),
      );
      created = Product(
        id: saved.id,
        name: saved.name,
        description: '',
        userId: list.userId,
        category: saved.category,
      );
      createdInCatalog = true;
    } else {
      created = await _products.createProduct(
        Product(
          id: '',
          name: textItem.name,
          description: '',
          userId: list.userId,
          category: category,
        ),
      );
      createdInCatalog = false;
    }

    final placed = await _place(
      created,
      textItem.quantity,
      locationId: inventoryId,
    );
    Future<void> discard() async {
      if (placed != null) {
        await _entries?.deleteEntry(OwnerId(created.userId), placed.id);
      }
      if (createdInCatalog) {
        await catalog!.deletePersonal(OwnerId(created.userId), created.id);
      } else {
        await _products.deleteProduct(created.id);
      }
    }

    await _orUndo(
      () => _collections.stockTextItem(
        list.id,
        item.id,
        inventoryId,
        created.id,
        onRejected: () => _undoRejected(discard, onRejected),
      ),
      discard,
    );
    return ManualInventoryMove(
      list: list,
      inventoryId: inventoryId,
      item: item,
      textItem: textItem,
      createdProduct: created,
      placedEntry: placed,
      createdInCatalog: createdInCatalog,
    );
  }

  /// Reverses [move], putting the item back on the shopping list and restoring
  /// only the stock that move changed.
  Future<void> undoManualMove(ManualInventoryMove move) async {
    if (!_shoppingOn) return;
    final textItem = move.textItem;
    if (textItem != null) {
      await _collections.updateTextItem(move.list.id, move.item.id, textItem);
      final created = move.createdProduct;
      if (created == null) return;
      final placed = move.placedEntry;
      if (placed != null) {
        await _entries?.deleteEntry(OwnerId(created.userId), placed.id);
      }
      if (move.createdInCatalog) {
        await _catalog?.deletePersonal(OwnerId(created.userId), created.id);
      } else {
        await _products.deleteProduct(created.id);
      }
      await _collections.removeProductFromCollection(
        move.inventoryId,
        created.id,
      );
      return;
    }

    final entries = _entries;
    if (entries != null) {
      final owner = OwnerId(move.item.userId);
      for (final entry in move.movedEntries) {
        await entries.moveEntry(owner, entry.id, locationId: entry.locationId);
      }
    }
    await _collections.moveProduct(
      move.inventoryId,
      move.list.id,
      move.item.id,
    );
  }

  Future<Product?> _lookupProduct(String userId, Product item) async {
    final catalog = _catalog;
    if (catalog != null) {
      final entry = await catalog.getPersonal(OwnerId(userId), item.id);
      if (entry != null) return productFromCatalogEntry(entry, userId);
    }
    return _products.getProductById(item.id);
  }

  Future<List<InventoryEntry>> _moveEntriesTo(
    Product product, {
    required String fromLocationId,
    required String toLocationId,
  }) async {
    final entries = _entries;
    if (entries == null) return const [];
    final owner = OwnerId(product.userId);
    final moved = <InventoryEntry>[];
    for (final entry in await entries.listEntries(owner)) {
      if ((entry.product.productId.value == product.id ||
              entry.legacyProductId == product.id) &&
          (entry.locationId == fromLocationId || entry.locationId == null)) {
        moved.add(entry);
        await entries.moveEntry(owner, entry.id, locationId: toLocationId);
      }
    }
    return moved;
  }

  /// Runs [write], and [undo] if it fails, so a retry starts clean.
  Future<void> _orUndo(
    Future<void> Function() write,
    Future<void> Function() undo,
  ) async {
    try {
      await write();
    } catch (_) {
      await undo();
      rethrow;
    }
  }

  void _undoRejected(
    Future<void> Function() undo,
    void Function()? onRejected,
  ) {
    // The product service logs a failed undo; the rejection is still reported.
    unawaited(
      undo()
          .then<void>((_) {}, onError: (Object _) {})
          .whenComplete(() => onRejected?.call()),
    );
  }

  /// Gives undated inventory batches an estimated expiry. The product
  /// document is not changed.
  Future<void> _dateUndated(Product product) async {
    final entries = _entries;
    if (!_expiryOn) return;
    final expiry = _shelfLife.estimateExpiration(product);
    if (entries == null || expiry == null) return;
    final owner = OwnerId(product.userId);
    final mine = [
      for (final entry in await entries.listEntries(owner))
        if (entry.product.productId.value == product.id &&
            entry.expiryDate == null &&
            entry.quantity > 0)
          entry,
    ];
    for (final entry in mine) {
      await entries.setEntryExpiry(
        owner,
        entry.id,
        expiryDate: expiry,
        estimated: true,
      );
    }
  }

  Future<InventoryEntry?> _place(
    Product product,
    int quantity, {
    String? locationId,
  }) async {
    final entries = _entries;
    if (entries == null || quantity < 1) return null;
    final expiry = _expiryOn ? _shelfLife.estimateExpiration(product) : null;
    return entries.addEntry(
      OwnerId(product.userId),
      product: product.snapshot,
      quantity: quantity,
      operationId: OperationId('bought-${product.id}-${product.name.hashCode}'),
      expiryDate: expiry,
      estimated: expiry != null,
      locationId: locationId,
    );
  }
}

/// What a successful manual [BoughtItemsService.moveToInventory] changed.
class ManualInventoryMove {
  const ManualInventoryMove({
    required this.list,
    required this.inventoryId,
    required this.item,
    this.movedEntries = const [],
    this.textItem,
    this.createdProduct,
    this.placedEntry,
    this.createdInCatalog = false,
  });

  final Collection list;
  final String inventoryId;
  final Product item;
  final List<InventoryEntry> movedEntries;
  final ShoppingTextItem? textItem;
  final Product? createdProduct;
  final InventoryEntry? placedEntry;
  final bool createdInCatalog;
}
