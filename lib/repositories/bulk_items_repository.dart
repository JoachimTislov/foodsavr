import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../interfaces/i_bulk_items_repository.dart';
import '../services/sync_status.dart';
import '../utils/collection_types.dart';

typedef _Write = void Function(WriteBatch batch);

@LazySingleton(as: IBulkItemsRepository)
class BulkItemsRepository implements IBulkItemsRepository {
  /// Firestore accepts at most this many operations in one batch.
  static const maxBatchSize = 500;

  final FirebaseFirestore _firestore;
  final SyncStatus _syncStatus;

  BulkItemsRepository(this._firestore, this._syncStatus);

  CollectionReference<Map<String, dynamic>> get _collections =>
      _firestore.collection('collections');

  Future<QuerySnapshot<Map<String, dynamic>>> _owned(
    CollectionReference<Map<String, dynamic>> collection,
    String userId,
  ) => collection.where('userId', isEqualTo: userId).get();

  static Set<String> _members(Map<String, dynamic> data) =>
      Set<String>.from(data['productIds'] as List? ?? const []);

  /// Commits [writes] in order, in batches of at most [maxBatchSize].
  Future<void> _commit(List<_Write> writes, void Function()? onRejected) async {
    if (writes.isEmpty) return;
    await _syncStatus.queue(() {
      final commits = <Future<void>>[];
      for (var start = 0; start < writes.length; start += maxBatchSize) {
        final batch = _firestore.batch();
        for (final write in writes.skip(start).take(maxBatchSize)) {
          write(batch);
        }
        commits.add(batch.commit());
      }
      return Future.wait(commits);
    }, onRejected: onRejected);
  }

  _Write _union(String collectionId, Iterable<String> ids) =>
      (batch) => batch.update(_collections.doc(collectionId), {
        'productIds': FieldValue.arrayUnion(ids.toList()),
      });

  _Write _remove(String collectionId, Iterable<String> ids) =>
      (batch) => batch.update(_collections.doc(collectionId), {
        'productIds': FieldValue.arrayRemove(ids.toList()),
      });

  /// The collections that still exist; an update of a deleted one would fail
  /// its whole batch.
  Future<Set<String>> _existingCollections(String userId) async => {
    for (final doc in (await _owned(_collections, userId)).docs) doc.id,
  };

  @override
  Future<BulkUndo> move(
    String userId,
    Set<String> productIds, {
    required String toId,
    String? fromId,
    void Function()? onRejected,
  }) async {
    final snapshot = await _owned(_collections, userId);
    final removed = <String, Set<String>>{};
    var alreadyThere = const <String>{};
    for (final doc in snapshot.docs) {
      final members = _members(doc.data());
      if (doc.id == toId) {
        alreadyThere = members;
        continue;
      }
      final isSource = fromId == null
          ? (doc.data()['type'] ?? CollectionType.inventory.name) ==
                CollectionType.inventory.name
          : doc.id == fromId;
      final moved = members.intersection(productIds);
      if (isSource && moved.isNotEmpty) removed[doc.id] = moved;
    }
    final added = productIds.difference(alreadyThere);

    await _commit([
      _union(toId, productIds),
      for (final MapEntry(:key, :value) in removed.entries) _remove(key, value),
    ], onRejected);

    return () async {
      final existing = await _existingCollections(userId);
      await _commit([
        for (final MapEntry(:key, :value) in removed.entries)
          if (existing.contains(key)) _union(key, value),
        if (added.isNotEmpty && existing.contains(toId)) _remove(toId, added),
      ], onRejected);
    };
  }

  @override
  Future<BulkUndo> delete(
    String userId,
    Set<String> productIds, {
    String? listId,
    Set<String> textItemIds = const {},
    void Function()? onRejected,
  }) async {
    final products = _firestore.collection('products');
    final stored = {
      if (productIds.isNotEmpty)
        for (final doc in (await _owned(products, userId)).docs)
          if (productIds.contains(doc.id) && doc.data()['isGlobal'] != true)
            doc.id: doc.data(),
    };
    final memberships = <String, Set<String>>{};
    final textItems = <String, Object?>{};
    for (final doc in (await _owned(_collections, userId)).docs) {
      final members = _members(doc.data()).intersection(stored.keys.toSet());
      if (members.isNotEmpty) memberships[doc.id] = members;
      if (doc.id != listId) continue;
      final items = doc.data()['textItems'] as Map? ?? const {};
      for (final id in textItemIds) {
        if (items[id] != null) textItems[id] = items[id];
      }
    }

    // Memberships go first, so a partly synced delete leaves no dangling IDs.
    await _commit([
      for (final MapEntry(:key, :value) in memberships.entries)
        _remove(key, value),
      if (textItems.isNotEmpty)
        (batch) => batch.update(_collections.doc(listId), {
          for (final id in textItems.keys) 'textItems.$id': FieldValue.delete(),
        }),
      for (final id in stored.keys) (batch) => batch.delete(products.doc(id)),
    ], onRejected);

    return () async {
      final existing = await _existingCollections(userId);
      await _commit([
        for (final MapEntry(:key, :value) in stored.entries)
          (batch) => batch.set(products.doc(key), value),
        for (final MapEntry(:key, :value) in memberships.entries)
          if (existing.contains(key)) _union(key, value),
        if (textItems.isNotEmpty && existing.contains(listId))
          (batch) => batch.update(_collections.doc(listId), {
            for (final MapEntry(:key, :value) in textItems.entries)
              'textItems.$key': value,
          }),
      ], onRejected);
    };
  }
}
