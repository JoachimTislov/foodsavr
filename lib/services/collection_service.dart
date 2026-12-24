import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:foodsavr/interfaces/i_validator.dart';
import 'package:foodsavr/validation/validation_error.dart';

import '../models/collection_model.dart';
import '../models/product_model.dart';
import '../models/shopping_text_item.dart';
import '../interfaces/i_collection_repository.dart';
import '../utils/collection_types.dart';

@lazySingleton
class CollectionService {
  final ICollectionRepository _collectionRepository;
  final IValidator<Collection> _collectionValidator;
  final Logger _logger;

  CollectionService(
    this._collectionRepository,
    this._collectionValidator,
    this._logger,
  );

  String _redactUserId(String userId) => userId.length <= 6
      ? '***'
      : '${userId.substring(0, 3)}***${userId.substring(userId.length - 3)}';

  /// Get all collections for a specific user
  Future<List<Collection>> getCollectionsForUser(
    String? userId, {
    CollectionType? type,
  }) async {
    if (userId == null) {
      _logger.w('No user logged in, returning empty collection list.');
      return [];
    }
    _logger.i(
      'Fetching collections for user: ${_redactUserId(userId)} with type: $type',
    );
    try {
      List<Collection> collections = await _collectionRepository.getCollections(
        userId,
      );
      if (type != null) {
        collections = collections.where((c) => c.type == type).toList();
      }
      _logger.i(
        'Successfully fetched ${collections.length} collections for user.',
      );
      return collections;
    } catch (e) {
      _logger.e('Error fetching user collections: $e');
      rethrow;
    }
  }

  /// Build a map of product ID → inventory names for the given product IDs
  Future<Map<String, List<String>>> getInventoryNamesForProducts(
    String userId,
    Set<String> productIds,
  ) async {
    _logger.i('Building inventory map for ${productIds.length} products');
    try {
      final collections = await getCollectionsForUser(userId);
      final inventoryMap = <String, List<String>>{};
      for (final collection in collections) {
        if (collection.type == CollectionType.inventory) {
          for (final pid in collection.productIds) {
            if (productIds.contains(pid)) {
              inventoryMap.putIfAbsent(pid, () => []).add(collection.name);
            }
          }
        }
      }
      return inventoryMap;
    } catch (e) {
      _logger.e('Error building inventory map: $e');
      rethrow;
    }
  }

  /// Find all inventories (CollectionType.inventory) that contain a specific product ID
  Future<List<Collection>> getInventoriesByProductId(
    String userId,
    String productId,
  ) async {
    _logger.i(
      'Finding inventories for product $productId and user ${_redactUserId(userId)}',
    );
    try {
      final collections = await getCollectionsForUser(userId);
      final inventories = collections
          .where(
            (c) =>
                c.type == CollectionType.inventory &&
                c.productIds.contains(productId),
          )
          .toList();
      _logger.i(
        'Found ${inventories.length} inventories for product $productId',
      );
      return inventories;
    } catch (e) {
      _logger.e('Error finding inventories for product: $e');
      rethrow;
    }
  }

  /// Get a specific collection by ID
  Future<Collection?> getCollection(String id) async {
    _logger.i('Fetching collection: $id');
    try {
      final collection = await _collectionRepository.get(id);
      if (collection != null) {
        _logger.i('Successfully fetched collection: ${collection.name}');
      }
      return collection;
    } catch (e) {
      _logger.e('Error fetching collection: $e');
      rethrow;
    }
  }

  /// The collection at [id] together with whether its membership is settled.
  ///
  /// See [ICollectionRepository.getSettled].
  Future<({Collection? collection, bool settled})> getSettledCollection(
    String id,
  ) => _collectionRepository.getSettled(id);

  Future<Collection> addCollection(Collection collection) async {
    _logger.i('Adding collection: ${collection.name}');
    final validationResult = _collectionValidator.validate(collection);
    if (!validationResult.isValid) {
      _logger.e('Validation failed for collection: ${collection.name}');
      throw ValidationException(validationResult.errors.first);
    }
    try {
      final added = await _collectionRepository.add(collection);
      _logger.i('Successfully added collection');
      return added;
    } catch (e) {
      _logger.e('Error adding collection: $e');
      rethrow;
    }
  }

  /// [base], or the first of "[base] 2", "[base] 3", ... that no name in
  /// [taken] already uses (ignoring case and surrounding space).
  static String uniqueName(String base, Iterable<String> taken) {
    final used = {for (final name in taken) name.trim().toLowerCase()};
    if (!used.contains(base.toLowerCase())) return base;
    var suffix = 2;
    while (used.contains('$base $suffix'.toLowerCase())) {
      suffix++;
    }
    return '$base $suffix';
  }

  /// Creates an empty [type] collection for [userId], named [baseName] or a
  /// numbered variant that none of the user's [type] collections has.
  Future<Collection> createWithDefaultName(
    String userId,
    CollectionType type, {
    required String baseName,
  }) async {
    final existing = await getCollectionsForUser(userId, type: type);
    final name = type == CollectionType.shoppingList
        ? ''
        : uniqueName(baseName, existing.map((c) => c.name));
    return addCollection(
      Collection(
        id: '',
        name: name,
        userId: userId,
        type: type,
        productIds: const [],
      ),
    );
  }

  /// Renames [collection]; a blank [name] keeps the current one.
  Future<Collection> rename(Collection collection, String name) async {
    final trimmed = name.trim();
    if (trimmed == collection.name) return collection;
    if (trimmed.isEmpty) {
      if (collection.type != CollectionType.shoppingList) return collection;
      final cleared = collection.copyWith(name: '');
      await updateCollection(cleared, metadataOnly: true);
      return cleared;
    }
    final renamed = collection.copyWith(name: trimmed);
    await updateCollection(renamed, metadataOnly: true);
    return renamed;
  }

  Future<void> updateCollection(
    Collection collection, {
    bool metadataOnly = false,
  }) async {
    _logger.i('Updating collection: ${collection.name}');
    final validationResult = _collectionValidator.validate(collection);
    if (!validationResult.isValid) {
      _logger.e('Validation failed for collection: ${collection.name}');
      throw ValidationException(validationResult.errors.first);
    }
    try {
      await _collectionRepository.update(
        collection,
        metadataOnly: metadataOnly,
      );
      _logger.i('Successfully updated collection');
    } catch (e) {
      _logger.e('Error updating collection: $e');
      rethrow;
    }
  }

  Future<void> deleteCollectionOnly(String id) async {
    try {
      await _collectionRepository.delete(id);
    } catch (e) {
      _logger.e('Error deleting collection: ${e.runtimeType}');
      rethrow;
    }
  }

  /// Resolve the members in collection order. Dangling IDs are dropped from
  /// the result and removed from the collection on a best-effort basis.
  Future<(Collection, List<Product>)> loadContents(
    Collection collection,
  ) async {
    final (resolved, visible, authoritative: _) = await resolveContents(
      collection,
    );
    return (resolved, visible);
  }

  /// Like [loadContents], and reports whether the server confirmed the result.
  Future<(Collection, List<Product>, {bool authoritative})> resolveContents(
    Collection collection,
  ) async {
    if (collection.productIds.isEmpty) {
      return (collection, <Product>[], authoritative: true);
    }
    final (:products, :authoritative) = await _collectionRepository
        .getMemberProducts(collection.userId);
    final byId = {for (final member in products) member.id: member};
    final visible = [for (final id in collection.productIds.toSet()) ?byId[id]];
    if (authoritative) {
      await _repairDangling(collection, byId.keys.toSet());
    }
    return (
      collection.copyWith(productIds: visible.map((p) => p.id).toList()),
      visible,
      authoritative: authoritative,
    );
  }

  Future<Map<String, int>> resolveCounts(
    String userId,
    List<Collection> collections,
  ) async {
    if (collections.every((collection) => collection.productIds.isEmpty)) {
      return {
        for (final collection in collections)
          collection.id: collection.itemCount,
      };
    }
    final (:products, :authoritative) = await _collectionRepository
        .getMemberProducts(userId);
    final ids = products.map((product) => product.id).toSet();
    if (authoritative) {
      await Future.wait(
        collections.map((collection) => _repairDangling(collection, ids)),
      );
    }
    return {
      for (final collection in collections)
        collection.id:
            collection.productIds.toSet().intersection(ids).length +
            collection.textItems.length,
    };
  }

  /// Removes exactly the IDs of [collection] missing from [resolvedIds] with a
  /// single write. A failed repair is logged and never fails the read.
  Future<void> _repairDangling(
    Collection collection,
    Set<String> resolvedIds,
  ) async {
    final missing = collection.productIds.toSet().difference(resolvedIds);
    if (missing.isEmpty) return;
    try {
      final confirmed = await Future.wait(
        missing.map(
          (id) async =>
              await _collectionRepository.isProductMissingOrUnreadable(
                id,
                ownerId: collection.userId,
              )
              ? id
              : null,
        ),
      );
      final dangling = confirmed.nonNulls.toList();
      if (dangling.isNotEmpty) {
        unawaited(_removeDangling(collection, dangling));
      }
    } catch (e) {
      _logger.e('Could not verify dangling product IDs: ${e.runtimeType}');
    }
  }

  Future<void> _removeDangling(
    Collection collection,
    List<String> missing,
  ) async {
    try {
      await _collectionRepository.pruneMissingProducts(collection.id, missing);
    } catch (e) {
      _logger.e(
        'Could not repair ${missing.length} dangling IDs in '
        'collection ${collection.id}: ${e.runtimeType}',
      );
    }
  }

  /// Add a product to a collection (update productIds list)
  Future<void> addProductToCollection(
    String collectionId,
    String productId,
  ) async {
    _logger.i('Adding product $productId to collection $collectionId');
    try {
      await _collectionRepository.addProduct(collectionId, productId);
      _logger.i('Successfully added product to collection');
    } catch (e) {
      _logger.e('Error adding product to collection: $e');
      rethrow;
    }
  }

  /// Add multiple products to a collection in a single atomic operation.
  Future<void> addProductsToCollection(
    String collectionId,
    List<String> productIds,
  ) async {
    _logger.i(
      'Adding ${productIds.length} products to collection $collectionId',
    );
    try {
      await _collectionRepository.addProducts(collectionId, productIds);
      _logger.i('Successfully added products to collection');
    } catch (e) {
      _logger.e('Error adding products to collection: $e');
      rethrow;
    }
  }

  /// Remove a product from a collection (update productIds list).
  /// [onRejected] reports a queued removal the server rejects later.
  Future<void> removeProductFromCollection(
    String collectionId,
    String productId, {
    void Function()? onRejected,
  }) async {
    _logger.i('Removing product $productId from collection $collectionId');
    try {
      await _collectionRepository.removeProduct(
        collectionId,
        productId,
        onRejected: onRejected,
      );
      _logger.i('Successfully removed product from collection');
    } catch (e) {
      _logger.e('Error removing product from collection: $e');
      rethrow;
    }
  }

  /// Move a product between two collections in one atomic write.
  /// [onRejected] reports a queued move the server rejects later.
  Future<void> moveProduct(
    String fromId,
    String toId,
    String productId, {
    void Function()? onRejected,
  }) async {
    _logger.i('Moving product $productId from $fromId to $toId');
    try {
      await _collectionRepository.moveProduct(
        fromId,
        toId,
        productId,
        onRejected: onRejected,
      );
      _logger.i('Successfully moved product');
    } catch (e) {
      _logger.e('Error moving product: $e');
      rethrow;
    }
  }

  /// Swaps a bought free-text item for the product [productId] in
  /// [inventoryId], in one atomic write.
  /// [onRejected] reports a queued write the server rejects later.
  Future<void> stockTextItem(
    String listId,
    String itemId,
    String inventoryId,
    String productId, {
    void Function()? onRejected,
  }) async {
    try {
      await _collectionRepository.stockTextItem(
        listId,
        itemId,
        inventoryId,
        productId,
        onRejected: onRejected,
      );
    } catch (e) {
      _logger.e('Error stocking text item: ${e.runtimeType}');
      rethrow;
    }
  }

  /// Longest stored free-text item name.
  static const maxTextItemLength = 200;

  /// Adds free-text [items] to a shopping list without creating products.
  /// Blank names are skipped.
  Future<void> addTextItems(
    String collectionId,
    Iterable<({String name, int quantity})> items,
  ) async {
    // Time-based IDs keep the items in the order they were added.
    final stamp = DateTime.now().microsecondsSinceEpoch;
    var index = 0;
    final added = <String, ShoppingTextItem>{
      for (final item in items)
        if (item.name.trim().isNotEmpty)
          '${ShoppingTextItem.idPrefix}${stamp}_'
              '${'${index++}'.padLeft(4, '0')}': _textItem(
            item.name,
            item.quantity,
          ),
    };
    _logger.i('Adding ${added.length} text items to $collectionId');
    try {
      await _collectionRepository.setTextItems(collectionId, added);
    } catch (e) {
      _logger.e('Error adding text items: ${e.runtimeType}');
      rethrow;
    }
  }

  /// Saves a changed free-text item; a blank name is rejected.
  Future<void> updateTextItem(
    String collectionId,
    String itemId,
    ShoppingTextItem item,
  ) async {
    if (item.name.trim().isEmpty) {
      throw ArgumentError.value(item.name, 'name', 'Must not be blank');
    }
    try {
      await _collectionRepository.setTextItems(collectionId, {
        itemId: _textItem(item.name, item.quantity),
      });
    } catch (e) {
      _logger.e('Error updating text item: ${e.runtimeType}');
      rethrow;
    }
  }

  ShoppingTextItem _textItem(String name, int quantity) {
    final trimmed = name.trim();
    return ShoppingTextItem(
      name: trimmed.length > maxTextItemLength
          ? trimmed.substring(0, maxTextItemLength)
          : trimmed,
      quantity: quantity < 1 ? 1 : quantity,
    );
  }

  /// [onRejected] reports a queued removal the server rejects later.
  Future<void> removeTextItem(
    String collectionId,
    String itemId, {
    void Function()? onRejected,
  }) async {
    try {
      await _collectionRepository.removeTextItem(
        collectionId,
        itemId,
        onRejected: onRejected,
      );
    } catch (e) {
      _logger.e('Error removing text item: ${e.runtimeType}');
      rethrow;
    }
  }
}
