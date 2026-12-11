import 'dart:async';

import 'package:injectable/injectable.dart';

import '../constants/product_categories.dart';
import '../contracts/ids.dart';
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

  BoughtItemsService(
    this._collections,
    this._products,
    this._shelfLife, {
    InventoryEntryApi? entries,
  }) : _entries = entries;

  /// Moves [item] of the shopping [list] into the inventory [inventoryId].
  /// A free-text item becomes a product. Undated quantity gets the estimated
  /// expiry date, if there is one; existing dates are kept. A failed or
  /// rejected move leaves the item as it was.
  /// [onRejected] reports a queued move the server rejects later.
  Future<void> moveToInventory({
    required Collection list,
    required String inventoryId,
    required Product item,
    void Function()? onRejected,
  }) async {
    final textItem = list.textItems[item.id];
    if (textItem == null) {
      final stored = await _products.getProductById(item.id);
      if (stored == null) throw StateError('The product is unavailable.');
      await _dateUndated(stored);
      await _orUndo(
        () => _collections.moveProduct(
          list.id,
          inventoryId,
          item.id,
          onRejected: () => _undoRejected(() async {}, onRejected),
        ),
        () async {},
      );
      return;
    }
    final created = await _products.createProduct(
      Product(
        id: '',
        name: textItem.name,
        description: '',
        userId: list.userId,
        category: ProductCategory.inferFromName(textItem.name),
      ),
    );
    final placed = await _place(created, textItem.quantity);
    Future<void> discard() async {
      if (placed != null) {
        await _entries?.deleteEntry(OwnerId(created.userId), placed.id);
      }
      await _products.deleteProduct(created.id);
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

  Future<InventoryEntry?> _place(Product product, int quantity) async {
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
    );
  }
}
