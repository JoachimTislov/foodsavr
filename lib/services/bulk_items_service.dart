import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../interfaces/i_bulk_items_repository.dart';
import 'product_service.dart';

/// Moves and deletes groups of items, each with an undo.
@lazySingleton
class BulkItemsService {
  final IBulkItemsRepository _repository;
  final ProductService _products;
  final Logger _logger;

  BulkItemsService(this._repository, this._products, this._logger);

  Future<BulkUndo> move(
    String userId,
    Set<String> productIds, {
    required String toId,
    String? fromId,
    void Function()? onRejected,
  }) => _run(
    () async => _invalidating(
      await _repository.move(
        userId,
        productIds,
        toId: toId,
        fromId: fromId,
        onRejected: _rejected(onRejected),
      ),
    ),
  );

  Future<BulkDeletion> delete(
    String userId,
    Set<String> productIds, {
    String? listId,
    Set<String> textItemIds = const {},
    void Function()? onRejected,
  }) => _run(() async {
    final deletion = await _repository.delete(
      userId,
      productIds,
      listId: listId,
      textItemIds: textItemIds,
      onRejected: _rejected(onRejected),
    );
    return (count: deletion.count, undo: _invalidating(deletion.undo));
  });

  /// A rejected write is rolled back, so the cached products are stale.
  void Function() _rejected(void Function()? onRejected) => () {
    _products.invalidateCache();
    onRejected?.call();
  };

  BulkUndo _invalidating(BulkUndo undo) => () async {
    try {
      await undo();
    } finally {
      _products.invalidateCache();
    }
  };

  /// Drops the cached products after a change.
  Future<T> _run<T>(Future<T> Function() change) async {
    try {
      return await change();
    } catch (e) {
      _logger.e('Bulk change failed: ${e.runtimeType}');
      rethrow;
    } finally {
      _products.invalidateCache();
    }
  }
}
