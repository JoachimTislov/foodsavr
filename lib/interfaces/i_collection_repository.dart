import '../models/collection_model.dart';
import '../models/product_model.dart';
import '../models/shopping_text_item.dart';
import 'i_repository.dart';

/// Abstract interface for collection data access operations.
/// Implementations can be in-memory, Firestore, or any other data source.
/// Extends the generic IRepository interface with collection-specific methods.
abstract class ICollectionRepository extends IRepository<Collection, String> {
  Future<List<Collection>> getCollections(
    String userId, {
    bool serverOnly = false,
  });

  /// The collection at [id], plus whether its membership snapshot is settled.
  ///
  /// Settled means the snapshot is not from cache and has no local writes
  /// still waiting for the server. Presence or absence of an item must not be
  /// treated as the server's decision until [settled] is true: an offline
  /// restart still shows the optimistic removal (or last cache) and is not a
  /// confirmation or a rejection.
  Future<({Collection? collection, bool settled})> getSettled(String id);

  /// Metadata-only edits preserve the membership read in the transaction.
  @override
  Future<void> update(Collection collection, {bool metadataOnly = false});

  /// Cached results can be displayed. Only authoritative results permit repair.
  Future<({List<Product> products, bool authoritative})> getMemberProducts(
    String userId,
  );

  /// Confirms missing or inaccessible products directly on the server.
  Future<bool> isProductMissingOrUnreadable(String id, {String? ownerId});

  /// Removals return while still queued offline. [onRejected] is called if the
  /// server rejects one after that.
  Future<void> removeProducts(
    String collectionId,
    Iterable<String> productIds, {
    void Function()? onRejected,
  });

  /// Removes each of [productIds] that is still a member and still missing or
  /// unreadable on the server, atomically with those checks. The removal
  /// commits only if [Collection.membershipRevision] is unchanged since those
  /// checks, so a concurrent re-add, even of a still-listed ID, makes it retry.
  ///
  /// Every other membership write increments that revision.
  Future<void> pruneMissingProducts(
    String collectionId,
    Iterable<String> productIds,
  );
  Future<void> addProduct(String collectionId, String productId);
  Future<void> addProducts(String collectionId, List<String> productIds);
  Future<void> removeProduct(
    String collectionId,
    String productId, {
    void Function()? onRejected,
  });

  /// Moves a member from [fromId] to [toId] in one atomic write, so the
  /// product is never left in neither. Like removals, it returns while still
  /// queued offline and reports a later rejection through [onRejected].
  Future<void> moveProduct(
    String fromId,
    String toId,
    String productId, {
    void Function()? onRejected,
  });

  /// Replaces the free-text item [itemId] of [listId] with the product
  /// [productId] in [inventoryId], in one atomic write. Like [moveProduct], it
  /// returns while still queued offline and reports a later rejection through
  /// [onRejected].
  Future<void> stockTextItem(
    String listId,
    String itemId,
    String inventoryId,
    String productId, {
    void Function()? onRejected,
  });
  Future<void> addCollectionsInBatch(List<Collection> collections);

  /// Adds or replaces the free-text [items], keyed by item ID.
  /// [onRejected] reports a queued write the server rejects later.
  Future<void> setTextItems(
    String collectionId,
    Map<String, ShoppingTextItem> items, {
    void Function()? onRejected,
  });

  /// Removes the free-text item [itemId].
  /// [onRejected] reports a queued removal the server rejects later.
  Future<void> removeTextItem(
    String collectionId,
    String itemId, {
    void Function()? onRejected,
  });
}
