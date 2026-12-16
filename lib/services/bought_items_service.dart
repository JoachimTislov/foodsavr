import 'dart:async';

import 'package:injectable/injectable.dart';

import '../constants/product_categories.dart';
import '../contracts/ids.dart';
import '../domains/catalogue/api.dart';
import '../domains/inventory/api.dart';
import '../models/collection_model.dart';
import '../models/product_model.dart';
import '../utils/shelf_life.dart';
import 'collection_service.dart';
import 'product_service.dart';

/// Moves bought shopping-list items into an inventory with an estimated expiry.
@lazySingleton
class BoughtItemsService {
  final CollectionService _collections;
  final ProductService _products;
  final ShelfLifeService _shelfLife;
  final InventoryEntryApi? _entries;
  final CatalogueApi? _catalogue;

  BoughtItemsService(
    this._collections,
    this._products,
    this._shelfLife, {
    InventoryEntryApi? entries,
    CatalogueApi? catalogue,
  }) : _entries = entries,
       _catalogue = catalogue;

  /// Moves [item] of the shopping [list] into the inventory [inventoryId].
  /// A free-text item becomes a personal catalogue entry with a dated inventory
  /// batch. Undated quantity gets the estimated expiry date, if there is one;
  /// existing dates are kept. A failed or rejected move leaves the item as it
  /// was.
  /// [onRejected] reports a queued move the server rejects later.
  Future<void> moveToInventory({
    required Collection list,
    required String inventoryId,
    required Product item,
    void Function()? onRejected,
  }) async {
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
      return;
    }

    final category = ProductCategory.inferFromName(textItem.name);
    final Product created;
    final bool createdInCatalogue;
    final catalogue = _catalogue;
    if (catalogue != null) {
      final saved = await catalogue.savePersonal(
        CatalogueEntry(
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
      createdInCatalogue = true;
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
      createdInCatalogue = false;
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
      if (createdInCatalogue) {
        await catalogue!.deletePersonal(OwnerId(created.userId), created.id);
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
  }

  Future<Product?> _lookupProduct(String userId, Product item) async {
    final catalogue = _catalogue;
    if (catalogue != null) {
      final entry = await catalogue.getPersonal(OwnerId(userId), item.id);
      if (entry != null) {
        return Product(
          id: entry.id,
          name: entry.name,
          description: entry.notes ?? '',
          userId: userId,
          category: entry.category,
          barcode: entry.barcode,
          imageUrl: entry.imageUrl,
          tags: entry.tags,
        );
      }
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
    final expiry = _shelfLife.estimateExpiration(product);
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
