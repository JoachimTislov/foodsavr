import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../contracts/ids.dart';
import '../domains/catalog/api.dart';
import '../models/collection_model.dart';
import '../models/product_model.dart';
import '../models/shopping_text_item.dart';
import '../interfaces/i_collection_repository.dart';
import '../services/sync_status.dart';
import '../utils/registration_mirror.dart';

/// Firestore implementation of ICollectionRepository.
/// Persists collection data in Firestore 'collections' collection.
@LazySingleton(as: ICollectionRepository)
class CollectionRepository implements ICollectionRepository {
  final FirebaseFirestore _firestore;
  final String _collectionName = 'collections';
  static const _membershipTimeout = Duration(seconds: 2);
  static const _transactionTimeout = Duration(seconds: 30);
  static const _offlineCodes = {'unavailable', 'deadline-exceeded'};

  /// Runs after membership products were read and before the commit, so tests
  /// can interleave a delete with the transaction.
  @visibleForTesting
  Future<void> Function()? afterMembershipRead;

  /// Runs after a membership transaction staged its writes and before it
  /// returns them for commit, so tests can delay the commit.
  @visibleForTesting
  Future<void> Function()? beforeMembershipCommit;

  /// Runs before a read-repair prune starts its transaction.
  @visibleForTesting
  Future<void> Function()? beforeDanglingPrune;

  /// Runs inside each read-repair prune attempt, after its reads and before
  /// its commit, so tests can interleave a re-add with that round trip.
  @visibleForTesting
  Future<void> Function()? beforePruneCommit;

  /// Counts membership writes queued offline.
  final SyncStatus _syncStatus;
  final CatalogApi? _catalog;

  CollectionRepository(this._firestore, this._syncStatus, {CatalogApi? catalog})
    : _catalog = catalog;

  /// Every membership write increments the revision (#511). A re-add of a
  /// listed ID leaves `productIds` unchanged; the increment still changes the
  /// document, so a read-repair transaction that read it conflicts and
  /// retries.
  static const _revisionField = Collection.revisionField;

  static Map<String, Object> _withRevisionBump(Map<String, Object> changes) => {
    ...changes,
    _revisionField: FieldValue.increment(1),
  };

  /// [collection] as a write that sets its membership. The client's copy of
  /// the revision is never written; the server increments its own.
  static Map<String, dynamic> _membershipData(Collection collection) =>
      collection.toJson()..[_revisionField] = FieldValue.increment(1);

  Future<bool> _hasPersonalCatalogEntry(
    String userId,
    String id, {
    bool serverOnly = false,
  }) async {
    final catalog = _catalog;
    if (catalog == null || userId.isEmpty) return false;
    try {
      return await catalog.getPersonal(
            OwnerId(userId),
            id,
            serverOnly: serverOnly,
          ) !=
          null;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      return false;
    }
  }

  Future<bool> _ownsLegacyProduct(
    Transaction transaction,
    String userId,
    String id,
  ) async {
    Map<String, dynamic>? data;
    try {
      data = (await transaction.get(
        _firestore.collection('products').doc(id),
      )).data();
    } on FirebaseException catch (e) {
      // Owner rules deny reading a missing product.
      if (e.code != 'permission-denied') rethrow;
    }
    return data != null && data['userId'] == userId && data['isGlobal'] != true;
  }

  Future<bool> _legacyProductExists(Transaction transaction, String id) async {
    try {
      return (await transaction.get(
        _firestore.collection('products').doc(id),
      )).exists;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      return false;
    }
  }

  /// Returns a validation error before any membership write is staged.
  Future<StateError?> _validateOwnedProducts(
    Transaction transaction,
    String userId,
    Iterable<String> productIds,
    Map<String, String> verifiedOwners,
  ) async {
    for (final id in productIds.toSet()) {
      if (await _ownsLegacyProduct(transaction, userId, id) ||
          await _hasPersonalCatalogEntry(userId, id)) {
        verifiedOwners[id] = userId;
        continue;
      }
      return _unavailableProduct(id);
    }
    return null;
  }

  StateError _unavailableProduct(String id) =>
      StateError('Product $id is unavailable. Reload and try again.');

  /// Verifies products and writes membership in one transaction. With
  /// [queue], a server that is unreachable, or slower than
  /// [_membershipTimeout] before any write is staged, falls back to [queue],
  /// the queued write that works offline. Permission and validation errors
  /// never fall back.
  ///
  /// Once an attempt has staged its writes, the call waits for the real
  /// outcome instead of falling back: a late commit must never land after a
  /// reported success and overwrite a later edit. After a fallback, no attempt,
  /// retries included, can stage a write.
  Future<void> _writeMembership(
    Future<StateError?> Function(Transaction, Map<String, String>, VoidCallback)
    write, {
    Future<void> Function()? queue,
  }) async {
    final verifiedOwners = <String, String>{};
    var readyToCommit = false;
    var staged = false;
    var expired = false;
    // Stops an attempt from staging writes after a fallback, and records that
    // an attempt staged them.
    void checkDeadline() {
      if (expired) throw TimeoutException('Membership transaction expired.');
      staged = true;
    }

    // Return validation errors through the callback to preserve their Dart
    // type on FlutterFire Web.
    final transaction = _firestore.runTransaction((transaction) async {
      if (expired) throw TimeoutException('Membership transaction expired.');
      verifiedOwners.clear();
      readyToCommit = false;
      final validationError = await write(
        transaction,
        verifiedOwners,
        checkDeadline,
      );
      if (validationError == null) await beforeMembershipCommit?.call();
      readyToCommit = validationError == null;
      return validationError;
    }, timeout: _transactionTimeout);
    StateError? error;
    try {
      if (queue == null) {
        error = await transaction;
      } else {
        final deadline = Completer<void>();
        final timer = Timer(_membershipTimeout, deadline.complete);
        final ({StateError? error})? outcome;
        try {
          outcome = await Future.any([
            transaction.then((error) => (error: error)),
            deadline.future.then((_) => null),
          ]);
        } finally {
          timer.cancel();
        }
        expired = outcome == null && !staged;
        if (!expired) {
          error = outcome == null ? await transaction : outcome.error;
        }
      }
    } on TimeoutException {
      if (queue == null || staged) rethrow;
      return queue();
    } on FirebaseException catch (e) {
      // Native platforms report the transaction timeout as deadline-exceeded.
      if (queue != null && !staged && _offlineCodes.contains(e.code)) {
        return queue();
      }
      if (!readyToCommit || e.code != 'permission-denied') rethrow;
      // A product can disappear after its transaction read. A server get
      // distinguishes that race from a denied collection write.
      for (final MapEntry(:key, :value) in verifiedOwners.entries) {
        if (await isProductMissingOrUnreadable(key, ownerId: value)) {
          throw _unavailableProduct(key);
        }
      }
      rethrow;
    }
    if (expired) {
      unawaited(transaction.then<void>((_) {}, onError: (_) {}));
      return queue!();
    }
    if (error != null) throw error;
  }

  /// Issues the unverified arrayUnion [write] that Firestore queues offline.
  /// It returns once the server acknowledges it, or after
  /// [SyncStatus.acknowledgementTimeout] while the write stays queued.
  ///
  /// A queued add can leave a dangling ID when it races a delete or names a
  /// foreign product; server reads hide and repair such references. A write
  /// the server rejects later is rolled back in the local cache and never
  /// replayed.
  Future<void> _queueMembership(
    Future<void> Function() write, {
    void Function()? onRejected,
  }) => _syncStatus.queue(write, onRejected: onRejected);

  Future<bool> _legacyProductMissingOnServer(String id) async {
    try {
      final snapshot = await _firestore
          .collection('products')
          .doc(id)
          .get(const GetOptions(source: Source.server));
      if (snapshot.exists) return false;
      return !snapshot.metadata.isFromCache &&
          !snapshot.metadata.hasPendingWrites;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      return true;
    }
  }

  @override
  Future<bool> isProductMissingOrUnreadable(
    String id, {
    String? ownerId,
  }) async {
    if (!await _legacyProductMissingOnServer(id)) return false;
    if (_catalog == null) return true;
    if (ownerId == null || ownerId.isEmpty) return false;
    return !await _hasPersonalCatalogEntry(ownerId, id, serverOnly: true);
  }

  @override
  Future<Collection> add(Collection collection) async {
    final docRef = collection.id.isEmpty
        ? _firestore.collection(_collectionName).doc()
        : _firestore.collection(_collectionName).doc(collection.id);
    final savedCollection = collection.id.isEmpty
        ? collection.copyWith(id: docRef.id)
        : collection;
    if (savedCollection.productIds.isEmpty) {
      await docRef.set(_membershipData(savedCollection));
      return savedCollection;
    }
    await _writeMembership(
      (transaction, verifiedProducts, checkDeadline) async {
        final error = await _validateOwnedProducts(
          transaction,
          savedCollection.userId,
          savedCollection.productIds,
          verifiedProducts,
        );
        if (error != null) return error;
        await afterMembershipRead?.call();
        checkDeadline();
        transaction.set(docRef, _membershipData(savedCollection));
        return null;
      },
      queue: () => _queueMembership(
        () => docRef.set({
          ..._membershipData(savedCollection),
          'productIds': FieldValue.arrayUnion(savedCollection.productIds),
        }, SetOptions(merge: true)),
      ),
    );
    return savedCollection;
  }

  @override
  Future<Collection?> get(String id) async {
    final doc = await _firestore.collection(_collectionName).doc(id).get();
    if (!doc.exists) return null;
    return Collection.fromJson(doc.data()!);
  }

  @override
  Future<({Collection? collection, bool settled})> getSettled(String id) async {
    final doc = await _firestore.collection(_collectionName).doc(id).get();
    // Invariant: only a server snapshot with no pending writes is settled.
    // `hasPendingWrites` covers a queued removal that has not flushed yet;
    // `isFromCache` covers an offline restart where the local cache still
    // reflects that optimistic write, or last-known membership the server
    // has not confirmed since. Either way, callers must not confirm or
    // withdraw a purchase from this snapshot.
    final settled = !doc.metadata.hasPendingWrites && !doc.metadata.isFromCache;
    if (!doc.exists) return (collection: null, settled: settled);
    return (collection: Collection.fromJson(doc.data()!), settled: settled);
  }

  @override
  Future<void> update(
    Collection collection, {
    bool metadataOnly = false,
  }) async {
    final docRef = _firestore.collection(_collectionName).doc(collection.id);
    if (metadataOnly) {
      await docRef.update(
        _withoutTextItems(collection)
          ..remove('productIds')
          ..remove(_revisionField),
      );
      return;
    }
    await _writeMembership((
      transaction,
      verifiedProducts,
      checkDeadline,
    ) async {
      final current = await transaction.get(docRef);
      if (!current.exists) return StateError('The collection is unavailable.');
      // Only IDs this write introduces must resolve; legacy IDs may remain.
      final existing = List<String>.from(
        current.data()?['productIds'] as List? ?? const [],
      ).toSet();
      final error = await _validateOwnedProducts(
        transaction,
        collection.userId,
        collection.productIds.toSet().difference(existing),
        verifiedProducts,
      );
      if (error != null) return error;
      await afterMembershipRead?.call();
      checkDeadline();
      transaction.update(
        docRef,
        _withoutTextItems(collection)
          ..[_revisionField] = FieldValue.increment(1),
      );
      return null;
    });
  }

  /// A full update must not overwrite items added since [collection] was read.
  Map<String, dynamic> _withoutTextItems(Collection collection) =>
      collection.toJson()..remove('textItems');

  @override
  Future<void> setTextItems(
    String collectionId,
    Map<String, ShoppingTextItem> items, {
    void Function()? onRejected,
  }) async {
    if (items.isEmpty) return;
    final docRef = _firestore.collection(_collectionName).doc(collectionId);
    final changes = <String, Object>{
      for (final MapEntry(:key, :value) in items.entries)
        'textItems.$key': value.toJson(),
    };
    await _queueMembership(
      () => docRef.update(changes),
      onRejected: onRejected,
    );
  }

  @override
  Future<void> removeTextItem(
    String collectionId,
    String itemId, {
    void Function()? onRejected,
  }) async {
    final docRef = _firestore.collection(_collectionName).doc(collectionId);
    await _queueMembership(
      () => docRef.update({'textItems.$itemId': FieldValue.delete()}),
      onRejected: onRejected,
    );
  }

  @override
  Future<void> delete(String id) async {
    await _firestore.collection(_collectionName).doc(id).delete();
  }

  @override
  Future<List<Collection>> getCollections(
    String userId, {
    bool serverOnly = false,
  }) async {
    final querySnapshot = await _firestore
        .collection(_collectionName)
        .where('userId', isEqualTo: userId)
        .get(serverOnly ? const GetOptions(source: Source.server) : null);
    return querySnapshot.docs
        .map((doc) => Collection.fromJson(doc.data()))
        .toList();
  }

  @override
  Future<({List<Product> products, bool authoritative})> getMemberProducts(
    String userId,
  ) async {
    // A direct get of a missing document cannot satisfy the owner read rule.
    final snapshot = await _firestore
        .collection('products')
        .where('userId', isEqualTo: userId)
        .get();
    final byId = <String, Product>{
      for (final doc in snapshot.docs)
        for (final product in [Product.fromJson(doc.data())])
          if (!product.isGlobal) product.id: product,
    };
    final catalog = _catalog;
    if (catalog != null) {
      for (final entry in await catalog.listPersonal(OwnerId(userId))) {
        byId[entry.id] = productFromCatalogEntry(entry, userId);
      }
    }
    return (
      products: byId.values.toList(),
      authoritative:
          !snapshot.metadata.isFromCache && !snapshot.metadata.hasPendingWrites,
    );
  }

  @override
  Future<void> addProduct(String collectionId, String productId) =>
      addProducts(collectionId, [productId]);

  @override
  Future<void> addProducts(String collectionId, List<String> productIds) async {
    if (productIds.isEmpty) return;
    final docRef = _firestore.collection(_collectionName).doc(collectionId);
    final membership = _withRevisionBump({
      'productIds': FieldValue.arrayUnion(productIds),
    });
    await _writeMembership((
      transaction,
      verifiedProducts,
      checkDeadline,
    ) async {
      final collection = await transaction.get(docRef);
      final userId = collection.data()?['userId'];
      if (userId is! String) {
        return StateError('The collection is unavailable.');
      }
      final error = await _validateOwnedProducts(
        transaction,
        userId,
        productIds,
        verifiedProducts,
      );
      if (error != null) return error;
      await afterMembershipRead?.call();
      checkDeadline();
      transaction.update(docRef, membership);
      return null;
    }, queue: () => _queueMembership(() => docRef.update(membership)));
  }

  @override
  Future<void> removeProduct(
    String collectionId,
    String productId, {
    void Function()? onRejected,
  }) => removeProducts(collectionId, [productId], onRejected: onRejected);

  @override
  Future<void> removeProducts(
    String collectionId,
    Iterable<String> productIds, {
    void Function()? onRejected,
  }) async {
    if (productIds.isEmpty) return;
    final docRef = _firestore.collection(_collectionName).doc(collectionId);
    final removal = _withRevisionBump({
      'productIds': FieldValue.arrayRemove(productIds.toList()),
    });
    // Offline, the write lands in the local cache and syncs on reconnect.
    await _queueMembership(
      () => docRef.update(removal),
      onRejected: onRejected,
    );
  }

  @override
  Future<void> moveProduct(
    String fromId,
    String toId,
    String productId, {
    void Function()? onRejected,
  }) async {
    final collections = _firestore.collection(_collectionName);
    final batch = _firestore.batch()
      ..update(
        collections.doc(fromId),
        _withRevisionBump({
          'productIds': FieldValue.arrayRemove([productId]),
        }),
      )
      ..update(
        collections.doc(toId),
        _withRevisionBump({
          'productIds': FieldValue.arrayUnion([productId]),
        }),
      );
    await _queueMembership(batch.commit, onRejected: onRejected);
  }

  @override
  Future<void> stockTextItem(
    String listId,
    String itemId,
    String inventoryId,
    String productId, {
    void Function()? onRejected,
  }) async {
    final collections = _firestore.collection(_collectionName);
    final batch = _firestore.batch()
      ..update(
        collections.doc(inventoryId),
        _withRevisionBump({
          'productIds': FieldValue.arrayUnion([productId]),
        }),
      )
      ..update(collections.doc(listId), {
        'textItems.$itemId': FieldValue.delete(),
      });
    await _queueMembership(batch.commit, onRejected: onRejected);
  }

  @override
  Future<void> pruneMissingProducts(
    String collectionId,
    Iterable<String> productIds,
  ) async {
    final docRef = _firestore.collection(_collectionName).doc(collectionId);
    await beforeDanglingPrune?.call();
    await _firestore
        .runTransaction<void>((transaction) async {
          // Read the collection first in every attempt. A missing product
          // reads as permission-denied and stays out of the read set, so a
          // concurrent write to the collection is what makes the commit
          // conflict and retry. Every membership write increments the
          // revision, so even a no-op re-add changes the document.
          final collection = await transaction.get(docRef);
          final members = _memberIds(collection);
          final userId = collection.data()?['userId'];
          if (_catalog != null && (userId is! String || userId.isEmpty)) return;
          final revision = _revisionOf(collection);
          final missing = <String>[];
          for (final id in productIds.toSet().where(members.contains)) {
            final present =
                await _legacyProductExists(transaction, id) ||
                (userId is String &&
                    await _hasPersonalCatalogEntry(
                      userId,
                      id,
                      serverOnly: true,
                    ));
            if (!present) missing.add(id);
          }
          await beforePruneCommit?.call();
          if (missing.isEmpty) return;
          // The commit requires the collection as read, so the revision is
          // still [revision] when this lands.
          transaction.update(docRef, {
            'productIds': FieldValue.arrayRemove(missing),
            _revisionField: revision + 1,
          });
        }, timeout: _transactionTimeout)
        .timeout(_membershipTimeout);
  }

  List<String> _memberIds(DocumentSnapshot<Map<String, dynamic>> snapshot) =>
      List<String>.from(snapshot.data()?['productIds'] as List? ?? const []);

  /// Collections written before #511 have no revision; they read as 0.
  static int _revisionOf(DocumentSnapshot<Map<String, dynamic>> snapshot) =>
      (snapshot.data()?[_revisionField] as num?)?.toInt() ?? 0;

  @override
  Future<void> addCollectionsInBatch(List<Collection> collections) async {
    final writes = [
      for (final collection in collections)
        (
          reference: _firestore
              .collection(_collectionName)
              .doc(collection.id.isEmpty ? null : collection.id),
          collection: collection,
        ),
    ];
    if (collections.any((collection) => collection.productIds.isNotEmpty)) {
      await _writeMembership(
        (transaction, verifiedProducts, checkDeadline) async {
          for (final collection in collections) {
            final error = await _validateOwnedProducts(
              transaction,
              collection.userId,
              collection.productIds,
              verifiedProducts,
            );
            if (error != null) return error;
          }
          await afterMembershipRead?.call();
          checkDeadline();
          for (final (:reference, :collection) in writes) {
            transaction.set(
              reference,
              _membershipData(collection.copyWith(id: reference.id)),
            );
          }
          return null;
        },
        queue: () => _queueMembership(() {
          final batch = _firestore.batch();
          for (final (:reference, :collection) in writes) {
            final data = _membershipData(collection.copyWith(id: reference.id));
            data['productIds'] = FieldValue.arrayUnion(collection.productIds);
            batch.set(reference, data, SetOptions(merge: true));
          }
          return batch.commit();
        }),
      );
      return;
    }

    final batch = _firestore.batch();
    for (final (:reference, :collection) in writes) {
      batch.set(
        reference,
        _membershipData(collection.copyWith(id: reference.id)),
      );
    }
    await batch.commit();
  }
}
