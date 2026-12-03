/// Puts back what a bulk change removed.
typedef BulkUndo = Future<void> Function();

/// Changes many items of one owner at once. Writes apply to the local cache at
/// once and sync later when offline; [onRejected] reports a later rejection.
abstract class IBulkItemsRepository {
  /// Adds [productIds] to the inventory [toId] and removes them from [fromId],
  /// or from every other inventory when [fromId] is null.
  Future<BulkUndo> move(
    String userId,
    Set<String> productIds, {
    required String toId,
    String? fromId,
    void Function()? onRejected,
  });

  /// Deletes the products [productIds], with their memberships, and the free
  /// text items [textItemIds] of the shopping list [listId].
  Future<BulkUndo> delete(
    String userId,
    Set<String> productIds, {
    String? listId,
    Set<String> textItemIds = const {},
    void Function()? onRejected,
  });
}
