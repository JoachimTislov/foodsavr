import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../contracts/ids.dart';
import '../domains/inventory/api.dart';
import '../models/collection_model.dart';
import '../models/inventory_command.dart';
import '../models/product_model.dart';
import '../utils/collection_types.dart';
import '../interfaces/i_product_repository.dart';
import '../services/sync_status.dart';

@LazySingleton(as: IProductRepository)
class ProductRepository implements IProductRepository {
  final FirebaseFirestore _firestore;
  final SyncStatus _syncStatus;
  final InventoryEntryApi? _entries;
  final String _collectionName = 'products';

  /// Runs between discovery and the atomic commit of a delete, so tests can
  /// interleave a membership write.
  @visibleForTesting
  Future<void> Function()? afterDiscovery;

  ProductRepository(
    this._firestore,
    this._syncStatus, {
    InventoryEntryApi? entries,
  }) : _entries = entries;

  static bool _matchesProduct(InventoryEntry entry, String productId) =>
      entry.product.productId.value == productId ||
      entry.legacyProductId == productId;

  Future<void> _deleteMatchingEntries(
    String userId,
    Set<String> productIds,
  ) async {
    final entries = _entries;
    if (entries == null || productIds.isEmpty) return;
    final owner = OwnerId(userId);
    for (final entry in await entries.listEntries(owner)) {
      if (productIds.any((id) => _matchesProduct(entry, id))) {
        await entries.deleteEntry(owner, entry.id);
      }
    }
  }

  @override
  Future<Product> add(Product product) async {
    final docRef = product.id.isEmpty
        ? _firestore.collection(_collectionName).doc()
        : _firestore.collection(_collectionName).doc(product.id);
    // A create always writes a new document, so a creation time carried over
    // from a copied draft is replaced.
    final now = _now();
    final savedProduct = product.copyWith(
      id: product.id.isEmpty ? docRef.id : product.id,
      createdAt: now,
      updatedAt: now,
    );
    // Offline, the write lands in the local cache and syncs on reconnect.
    await _syncStatus.queue(() => docRef.set(savedProduct.toJson()));
    return savedProduct;
  }

  @override
  Future<Product?> get(String id) async {
    final doc = await _firestore
        .collection(_collectionName)
        .doc(id.toString())
        .get();
    if (!doc.exists) return null;
    return Product.fromJson(doc.data()!);
  }

  @override
  Future<void> update(Product product) async {
    // An edit never rewrites the creation time.
    final fields = product.copyWith(updatedAt: _now()).toJson()
      ..remove('createdAt');
    await _syncStatus.queue(
      () =>
          _firestore.collection(_collectionName).doc(product.id).update(fields),
    );
  }

  /// Write times come from the client clock in UTC, so a write queued
  /// offline keeps the time it was made (see specs/data-model.md).
  static DateTime _now() => clock.now().toUtc();

  @override
  Future<void> updateStock(
    String userId,
    Product product,
    List<InventoryCommand> commands, {
    void Function()? onRejected,
  }) async {
    await _syncStatus.queue(() {
      final batch = _firestore.batch();
      // Quantity and expiry stay on inventory entries. The inbox still
      // records the command; the product document is left unchanged.
      final inbox = _firestore
          .collection('owners')
          .doc(userId)
          .collection('rawEvents');
      for (final command in commands) {
        batch.set(inbox.doc(command.id), {
          'id': command.id,
          'ownerId': userId,
          'source': 'userCommand',
          'provider': null,
          'externalId': command.externalId,
          'occurredAt': Timestamp.fromDate(command.occurredAt),
          'receivedAt': FieldValue.serverTimestamp(),
          'schemaVersion': 1,
          'payload': {
            'type': command.type.name,
            'productId': command.productId,
            'quantity': command.quantity,
            'expirationDate': command.expirationDate?.toUtc().toIso8601String(),
            if (command.estimated) 'estimated': true,
            if (command.unmatched) 'unmatched': true,
            'registeredAt': ?command.registeredAt?.toUtc().toIso8601String(),
            'productName': command.productName,
            'barcode': command.barcode,
            'category': command.category,
            'dismissesEventId': ?command.dismissesEventId,
          },
        });
      }
      return batch.commit();
    }, onRejected: onRejected);
  }

  @override
  Future<void> revertImport(
    String userId,
    String importEventId,
    List<String> productIds, {
    void Function()? onRejected,
  }) async {
    // Only what still exists: the rules reject deleting a missing document.
    final removed = [
      // A whereIn filter takes at most 30 values.
      for (var start = 0; start < productIds.length; start += 30)
        for (final doc
            in (await _firestore
                    .collection(_collectionName)
                    .where('userId', isEqualTo: userId)
                    .where(
                      FieldPath.documentId,
                      whereIn: productIds.skip(start).take(30).toList(),
                    )
                    .get())
                .docs)
          doc.reference,
    ];
    final collections = await _firestore
        .collection('collections')
        .where('userId', isEqualTo: userId)
        .get();
    // One revert per import: the inbox is create-only, so the same id again
    // fails the whole batch.
    final externalId = 'revert-${importEventId.split(':').last}';
    final id = 'userCommand:app:$externalId';
    await _syncStatus.queue(() {
      final batch = _firestore.batch();
      for (final collection in collections.docs) {
        if (_productIds(collection).any(productIds.contains)) {
          batch.update(collection.reference, _membershipRemoval(productIds));
        }
      }
      for (final product in removed) {
        batch.delete(product);
      }
      batch.set(
        _firestore
            .collection('owners')
            .doc(userId)
            .collection('rawEvents')
            .doc(id),
        {
          'id': id,
          'ownerId': userId,
          'source': 'userCommand',
          'provider': null,
          'externalId': externalId,
          'occurredAt': Timestamp.now(),
          'receivedAt': FieldValue.serverTimestamp(),
          'schemaVersion': 1,
          'payload': {
            'type': InventoryCommandType.dismissed.name,
            'dismissesEventId': importEventId,
            'productIds': productIds,
          },
        },
      );
      return batch.commit();
    }, onRejected: onRejected);
    await _deleteMatchingEntries(userId, productIds.toSet());
  }

  @override
  Future<void> delete(String id) async {
    final reference = _firestore.collection(_collectionName).doc(id);
    final DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await reference.get();
    } on FirebaseException catch (e) {
      // A missing document cannot satisfy the owner read rule, so a second
      // delete of an id the UI still shows is a no-op (#815).
      if (e.code == 'not-found' || e.code == 'permission-denied') return;
      rethrow;
    }
    if (!snapshot.exists) return;

    final product = Product.fromJson(snapshot.data()!);
    // Discovery can use the local cache. The batch queues offline and its
    // Future completes on server acknowledgement.
    // A collection created after discovery, or written by a legacy client, is
    // repaired on read (see CollectionService.loadContents).
    final collections = product.isGlobal
        ? const <DocumentReference<Map<String, dynamic>>>[]
        : await _ownerCollectionRefs(product.userId, serverOnly: false);
    await afterDiscovery?.call();
    try {
      await _commitProductDelete(reference, collections);
    } on FirebaseException catch (e) {
      // An update against a collection removed since discovery can reject
      // the entire queued batch. Retry only after confirming that a discovered
      // collection is gone. Firestore itself retries transient failures.
      if (collections.isEmpty ||
          (e.code != 'not-found' && e.code != 'permission-denied')) {
        rethrow;
      }
      final current = await _ownerCollectionRefs(product.userId);
      if (collections.every(current.contains)) rethrow;
      await _commitProductDelete(reference, current);
    }
    if (!product.isGlobal) {
      await _deleteMatchingEntries(product.userId, {id});
    }
  }

  Future<void> _commitProductDelete(
    DocumentReference<Map<String, dynamic>> product,
    List<DocumentReference<Map<String, dynamic>>> collections,
  ) {
    final batch = _firestore.batch();
    for (final collection in collections) {
      batch.update(collection, _membershipRemoval([product.id]));
    }
    batch.delete(product);
    return batch.commit();
  }

  Future<List<DocumentReference<Map<String, dynamic>>>> _ownerCollectionRefs(
    String userId, {
    bool serverOnly = true,
  }) async {
    final snapshot = await _firestore
        .collection('collections')
        .where('userId', isEqualTo: userId)
        .get(serverOnly ? const GetOptions(source: Source.server) : null);
    return [for (final doc in snapshot.docs) doc.reference];
  }

  /// Resolves memberships from the current versions of discovered siblings.
  Future<Set<String>> _siblingProductIds(
    Transaction transaction,
    Iterable<DocumentReference<Map<String, dynamic>>> references,
  ) async {
    final ids = <String>{};
    for (final reference in references) {
      try {
        ids.addAll(_productIds(await transaction.get(reference)));
      } on FirebaseException catch (e) {
        // The owner query established access at discovery. The read rules
        // deny a document get if that sibling has since been deleted.
        if (e.code != 'permission-denied') rethrow;
      }
    }
    return ids;
  }

  /// A missing or inaccessible product cannot be moved or deleted.
  Future<bool> _isOwnedProduct(
    Transaction transaction,
    DocumentReference<Map<String, dynamic>> reference,
    String owner,
  ) async {
    try {
      final data = (await transaction.get(reference)).data();
      return data?['userId'] == owner && data?['isGlobal'] != true;
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return false;
      rethrow;
    }
  }

  List<String> _productIds(DocumentSnapshot<Map<String, dynamic>> snapshot) =>
      List<String>.from(snapshot.data()?['productIds'] as List? ?? const []);

  /// Every membership write increments the collection's revision (#511).
  static Map<String, Object> _membershipRemoval(List<String> ids) => {
    'productIds': FieldValue.arrayRemove(ids),
    Collection.revisionField: FieldValue.increment(1),
  };

  @override
  Future<void> deleteCollection(
    Collection source, {
    String? destinationId,
  }) async {
    if (destinationId == source.id) {
      throw ArgumentError('The destination must differ from the source.');
    }

    final collections = _firestore.collection('collections');
    final sourceRef = collections.doc(source.id);
    if (source.type == CollectionType.shoppingList) {
      if (destinationId != null) {
        throw ArgumentError('Shopping list products cannot be moved.');
      }
      await sourceRef.delete();
      return;
    }
    final products = await _firestore
        .collection(_collectionName)
        .where('userId', isEqualTo: source.userId)
        .get(const GetOptions(source: Source.server));
    final ownedProducts = {
      for (final doc in products.docs)
        if (doc.data()['isGlobal'] != true) doc.id: doc.reference,
    };
    final others = destinationId == null
        ? [
            for (final reference in await _ownerCollectionRefs(source.userId))
              if (reference.id != source.id) reference,
          ]
        : const <DocumentReference<Map<String, dynamic>>>[];
    await afterDiscovery?.call();

    var deletedLegacyIds = const <String>[];
    var sharedSiblingIds = const <String>{};

    // Return validation errors through the transaction so the Dart type and
    // message survive FlutterFire Web's JavaScript boundary.
    final error = await _firestore.runTransaction<StateError?>((
      transaction,
    ) async {
      deletedLegacyIds = const <String>[];
      sharedSiblingIds = const <String>{};

      final currentSource = await transaction.get(sourceRef);
      if (currentSource.data()?['userId'] != source.userId) {
        return StateError('The source collection is unavailable.');
      }

      if (currentSource.data()?['type'] == CollectionType.shoppingList.name) {
        return StateError('The source is no longer an inventory.');
      }
      final ids = _productIds(currentSource).toSet();
      final resolvedIds = ids.where(ownedProducts.containsKey).toList();

      if (destinationId != null) {
        final targetRef = collections.doc(destinationId);
        final target = await transaction.get(targetRef);
        final data = target.data();
        if (data?['userId'] != source.userId ||
            (data?['type'] ?? CollectionType.inventory.name) !=
                CollectionType.inventory.name) {
          return StateError('The destination inventory is unavailable.');
        }
        // The move follows the source membership read here, not the owner
        // query: a listed product recreated under the same ID after that query
        // must move too (#511).
        final moved = <String>[];
        for (final id in ids) {
          final known = ownedProducts[id];
          if (known != null) {
            // Products deleted after the query must not enter the destination.
            if (!await _isOwnedProduct(transaction, known, source.userId)) {
              return StateError('A product was deleted. Reload and try again.');
            }
            moved.add(id);
          } else if (await _isOwnedProduct(
            transaction,
            _firestore.collection(_collectionName).doc(id),
            source.userId,
          )) {
            moved.add(id);
          }
          // Otherwise the ID is dangling (missing or unreadable): skip it.
        }
        if (moved.isNotEmpty) {
          transaction.update(targetRef, {
            'productIds': FieldValue.arrayUnion(moved),
            Collection.revisionField: FieldValue.increment(1),
          });
        }
      } else {
        // The owner query and sibling discovery happened before this
        // transaction. If a new member appeared meanwhile, retry the
        // operation with a fresh product query.
        if (ids.difference(source.productIds.toSet()).isNotEmpty) {
          return StateError(
            'Collection membership changed. Reload and try again.',
          );
        }
        final sharedIds = await _siblingProductIds(transaction, others);
        sharedSiblingIds = sharedIds;
        final deletable = [
          for (final id in resolvedIds)
            if (!sharedIds.contains(id) &&
                await _isOwnedProduct(
                  transaction,
                  ownedProducts[id]!,
                  source.userId,
                ))
              id,
        ];
        deletedLegacyIds = deletable;
        for (final id in deletable) {
          transaction.delete(ownedProducts[id]!);
        }
      }
      transaction.delete(sourceRef);
      return null;
    });
    if (error != null) throw error;

    final entries = _entries;
    if (entries != null) {
      final owner = OwnerId(source.userId);
      final current = await entries.listEntries(owner);
      if (destinationId != null) {
        for (final entry in current) {
          if (entry.locationId == source.id) {
            await entries.moveEntry(owner, entry.id, locationId: destinationId);
          }
        }
      } else {
        final deleted = deletedLegacyIds.toSet();
        for (final entry in current) {
          if (entry.locationId == source.id) {
            final isShared =
                sharedSiblingIds.contains(entry.product.productId.value) ||
                (entry.legacyProductId != null &&
                    sharedSiblingIds.contains(entry.legacyProductId));
            if (isShared) {
              await entries.moveEntry(owner, entry.id, locationId: null);
            } else {
              await entries.deleteEntry(owner, entry.id);
            }
          } else if (entry.locationId == null &&
              deleted.any((id) => _matchesProduct(entry, id))) {
            await entries.deleteEntry(owner, entry.id);
          }
        }
      }
    }
  }

  @override
  Future<List<Product>> getProducts(String userId) async {
    final querySnapshot = await _firestore
        .collection(_collectionName)
        .where('userId', isEqualTo: userId)
        .where('isGlobal', isEqualTo: false)
        .get();
    return querySnapshot.docs
        .map((doc) => Product.fromJson(doc.data()))
        .where((product) => product.registryType != 'personal')
        .toList();
  }

  @override
  Future<List<Product>> getPersonalProducts(String userId) async {
    final querySnapshot = await _firestore
        .collection(_collectionName)
        .where('userId', isEqualTo: userId)
        .where('registryType', isEqualTo: 'personal')
        .get();
    return querySnapshot.docs
        .map((doc) => Product.fromJson(doc.data()))
        .toList();
  }

  @override
  Future<List<Product>> getGlobalProducts() async {
    final querySnapshot = await _firestore
        .collection(_collectionName)
        .where('isGlobal', isEqualTo: true)
        .get();
    return querySnapshot.docs
        .map((doc) => Product.fromJson(doc.data()))
        .toList();
  }
}
