import 'dart:async';

import 'package:injectable/injectable.dart';

import '../constants/product_categories.dart';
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

  BoughtItemsService(this._collections, this._products, this._shelfLife);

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
      // The row may be stale, so the stored product is dated.
      final stored = await _products.getProductById(item.id);
      if (stored == null) throw StateError('The product is unavailable.');
      final dated = _dated(stored);
      Future<void> restore() async {
        if (dated != stored) await _products.updateProduct(stored);
      }

      if (dated != stored) await _products.updateProduct(dated);
      await _orUndo(
        () => _collections.moveProduct(
          list.id,
          inventoryId,
          item.id,
          onRejected: () => _undoRejected(restore, onRejected),
        ),
        restore,
      );
      return;
    }
    final created = await _products.createProduct(
      _dated(
        Product(
          id: '',
          name: textItem.name,
          description: '',
          userId: list.userId,
          nonExpiringQuantity: textItem.quantity,
          category: ProductCategory.inferFromName(textItem.name),
        ),
      ),
    );
    Future<void> discard() => _products.deleteProduct(created.id);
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

  Product _dated(Product product) {
    if (product.nonExpiringQuantity <= 0) return product;
    final expiry = _shelfLife.estimateExpiration(product);
    if (expiry == null) return product;
    return product
        .copyWith(nonExpiringQuantity: 0)
        .withExpiry(expiry, quantity: product.nonExpiringQuantity);
  }
}
