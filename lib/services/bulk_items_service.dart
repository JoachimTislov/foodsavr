import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../interfaces/i_bulk_items_repository.dart';
import 'owned_stock.dart';
import 'product_service.dart';

/// Moves and deletes groups of items, each with an undo.
@lazySingleton
class BulkItemsService {
  final IBulkItemsRepository _repository;
  final ProductService _products;
  final Logger _logger;
  final OwnedStock? _stock;

  BulkItemsService(
    this._repository,
    this._products,
    this._logger, {
    OwnedStock? stock,
  }) : _stock = stock;

  Future<BulkUndo> move(
    String userId,
    Set<String> productIds, {
    required String toId,
    String? fromId,
    void Function()? onRejected,
  }) => _run(
    userId,
    () async => _invalidating(
      userId,
      await _repository.move(
        userId,
        productIds,
        toId: toId,
        fromId: fromId,
        onRejected: _rejected(userId, onRejected),
      ),
    ),
  );

  Future<BulkDeletion> delete(
    String userId,
    Set<String> productIds, {
    String? listId,
    Set<String> textItemIds = const {},
    void Function()? onRejected,
  }) => _run(userId, () async {
    final deletion = await _repository.delete(
      userId,
      productIds,
      listId: listId,
      textItemIds: textItemIds,
      onRejected: _rejected(userId, onRejected),
    );
    return (
      count: deletion.count,
      undo: _invalidating(
        userId,
        deletion.undo,
        restoredProductIds: productIds,
      ),
    );
  });

  /// A rejected write is rolled back, so the cached products are stale.
  void Function() _rejected(String userId, void Function()? onRejected) => () {
    _products.invalidateCache();
    _stock?.invalidateCache(userId);
    onRejected?.call();
  };

  BulkUndo _invalidating(
    String userId,
    BulkUndo undo, {
    Set<String> restoredProductIds = const {},
  }) => () async {
    try {
      await undo();
    } finally {
      _products.invalidateCache();
      if (restoredProductIds.isNotEmpty) {
        _stock?.forgetRemoved(userId, productIds: restoredProductIds);
      } else {
        _stock?.invalidateCache(userId);
      }
    }
  };

  /// Drops the cached products after a change.
  Future<T> _run<T>(String userId, Future<T> Function() change) async {
    try {
      return await change();
    } catch (e) {
      _logger.e('Bulk change failed: ${e.runtimeType}');
      rethrow;
    } finally {
      _products.invalidateCache();
      _stock?.invalidateCache(userId);
    }
  }
}
