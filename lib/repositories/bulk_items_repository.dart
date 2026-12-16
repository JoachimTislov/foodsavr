import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../contracts/ids.dart';
import '../domains/inventory/api.dart';
import '../interfaces/i_bulk_items_repository.dart';
import '../models/collection_model.dart';
import '../services/sync_status.dart';
import '../utils/collection_types.dart';

/// One operation of a batch.
sealed class _Write {
  const _Write();

  /// The collection this operation updates, if any.
  String? get collectionId;
}

/// A product write.
final class _ProductWrite extends _Write {
  const _ProductWrite(this.apply);

  final void Function(WriteBatch) apply;

  @override
  String? get collectionId => null;
}

/// An update of a collection that adds [added] to and removes [removed] from
/// its products and sets [fields]. Updates of one collection in one batch
/// merge into one write, so a membership change increments its revision
/// exactly once; the rules deny a second increment.
final class _CollectionUpdate extends _Write {
  const _CollectionUpdate(
    this.collectionId, {
    this.added = const {},
    this.removed = const {},
    this.fields = const {},
  });

  @override
  final String collectionId;
  final Set<String> added;
  final Set<String> removed;
  final Map<String, Object?> fields;

  _CollectionUpdate merge(_CollectionUpdate other) {
    final merged = _CollectionUpdate(
      collectionId,
      added: {...added, ...other.added},
      removed: {...removed, ...other.removed},
      fields: {...fields, ...other.fields},
    );
    // One write cannot both add and remove products; no caller does both.
    if (merged.added.isNotEmpty && merged.removed.isNotEmpty) {
      throw StateError('Both adds and removes products of $collectionId');
    }
    return merged;
  }

  Map<String, Object?> get changes => {
    ...fields,
    if (added.isNotEmpty) 'productIds': FieldValue.arrayUnion(added.toList()),
    if (removed.isNotEmpty)
      'productIds': FieldValue.arrayRemove(removed.toList()),
    if (added.isNotEmpty || removed.isNotEmpty)
      Collection.revisionField: FieldValue.increment(1),
  };
}

@LazySingleton(as: IBulkItemsRepository)
class BulkItemsRepository implements IBulkItemsRepository {
  /// Firestore accepts at most this many operations in one batch.
  static const maxBatchSize = 500;

  final FirebaseFirestore _firestore;
  final SyncStatus _syncStatus;
  final InventoryEntryApi? _entries;

  BulkItemsRepository(
    this._firestore,
    this._syncStatus, {
    InventoryEntryApi? entries,
  }) : _entries = entries;

  static bool _matchesAny(InventoryEntry entry, Set<String> productIds) =>
      productIds.contains(entry.product.productId.value) ||
      (entry.legacyProductId != null &&
          productIds.contains(entry.legacyProductId));

  CollectionReference<Map<String, dynamic>> get _collections =>
      _firestore.collection('collections');

  Future<QuerySnapshot<Map<String, dynamic>>> _owned(
    CollectionReference<Map<String, dynamic>> collection,
    String userId,
  ) => collection.where('userId', isEqualTo: userId).get();

  static Set<String> _members(Map<String, dynamic> data) =>
      Set<String>.from(data['productIds'] as List? ?? const []);

  /// Commits [groups] in batches of at most [maxBatchSize], never splitting a
  /// group, so its writes are applied or rejected together. [skipGone] suits
  /// only deletes and their undo, where a vanished collection's updates are
  /// moot; a move must be rejected whole.
  Future<void> _commit(
    String userId,
    List<List<_Write>> groups,
    void Function()? onRejected, {
    bool skipGone = false,
  }) async {
    final batches = <List<_Write>>[];
    for (final group in groups) {
      if (batches.isEmpty ||
          batches.last.length + group.length > maxBatchSize) {
        batches.add([]);
      }
      batches.last.addAll(group);
    }
    if (batches.isEmpty) return;
    await _syncStatus.queue(
      () => Future.wait([
        for (final writes in batches)
          _commitBatch(userId, writes, skipGone: skipGone),
      ]),
      onRejected: onRejected,
    );
  }

  /// A collection deleted since discovery rejects the whole batch; with
  /// [skipGone] it is committed again without that collection's updates.
  Future<void> _commitBatch(
    String userId,
    List<_Write> writes, {
    required bool skipGone,
  }) async {
    Future<void> commit(List<_Write> writes) {
      final batch = _firestore.batch();
      final updates = <String, _CollectionUpdate>{};
      for (final write in writes) {
        switch (write) {
          case _ProductWrite(:final apply):
            apply(batch);
          case _CollectionUpdate(:final collectionId):
            updates.update(
              collectionId,
              (update) => update.merge(write),
              ifAbsent: () => write,
            );
        }
      }
      for (final update in updates.values) {
        batch.update(_collections.doc(update.collectionId), update.changes);
      }
      return batch.commit();
    }

    try {
      await commit(writes);
    } on FirebaseException catch (e) {
      if (!skipGone ||
          (e.code != 'not-found' && e.code != 'permission-denied')) {
        rethrow;
      }
      final existing = await _existingCollections(userId, serverOnly: true);
      final remaining = [
        for (final write in writes)
          if (write.collectionId == null ||
              existing.contains(write.collectionId))
            write,
      ];
      if (remaining.length == writes.length) rethrow;
      if (remaining.isNotEmpty) {
        await _commitBatch(userId, remaining, skipGone: true);
      }
    }
  }

  static _Write _union(String collectionId, Iterable<String> ids) =>
      _CollectionUpdate(collectionId, added: ids.toSet());

  static _Write _remove(String collectionId, Iterable<String> ids) =>
      _CollectionUpdate(collectionId, removed: ids.toSet());

  /// The collections that still exist; an update of a deleted one would fail
  /// its whole batch.
  Future<Set<String>> _existingCollections(
    String userId, {
    bool serverOnly = false,
  }) async {
    final snapshot = await _collections
        .where('userId', isEqualTo: userId)
        .get(serverOnly ? const GetOptions(source: Source.server) : null);
    return {for (final doc in snapshot.docs) doc.id};
  }

  /// Splits [ids] so that each part's product writes and membership writes fit
  /// in one batch.
  static List<Set<String>> _parts(
    Iterable<String> ids,
    Map<String, Set<String>> memberships,
  ) {
    final parts = <Set<String>>[];
    var touched = <String>{};
    for (final id in ids) {
      final own = {
        for (final MapEntry(:key, :value) in memberships.entries)
          if (value.contains(id)) key,
      };
      if (parts.isEmpty ||
          parts.last.length + 1 + touched.union(own).length > maxBatchSize) {
        parts.add({});
        touched = {};
      }
      parts.last.add(id);
      touched.addAll(own);
    }
    return parts;
  }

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

    final owner = OwnerId(userId);
    final movedEntries = <(InventoryEntryId, String?)>[];
    if (_entries != null && productIds.isNotEmpty) {
      for (final entry in await _entries.listEntries(owner)) {
        if (!_matchesAny(entry, productIds)) continue;
        if (fromId != null &&
            entry.locationId != null &&
            entry.locationId != fromId) {
          continue;
        }
        if (entry.locationId == toId) continue;
        movedEntries.add((entry.id, entry.locationId));
      }
    }

    await _commit(userId, [
      [_union(toId, productIds)],
      for (final MapEntry(:key, :value) in removed.entries)
        [_remove(key, value)],
    ], onRejected);

    for (final (entryId, _) in movedEntries) {
      await _entries!.moveEntry(owner, entryId, locationId: toId);
    }

    return () async {
      final existing = await _existingCollections(userId);
      await _commit(userId, [
        for (final MapEntry(:key, :value) in removed.entries)
          if (existing.contains(key)) [_union(key, value)],
        if (added.isNotEmpty && existing.contains(toId)) [_remove(toId, added)],
      ], onRejected);
      for (final (entryId, previousLocation) in movedEntries) {
        final target =
            previousLocation != null && existing.contains(previousLocation)
            ? previousLocation
            : null;
        await _entries!.moveEntry(owner, entryId, locationId: target);
      }
    };
  }

  @override
  Future<BulkDeletion> delete(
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
    final owner = OwnerId(userId);
    final removedEntries = _entries != null && productIds.isNotEmpty
        ? [
            for (final entry in await _entries.listEntries(owner))
              if (_matchesAny(entry, productIds)) entry,
          ]
        : const <InventoryEntry>[];

    final memberTargets = {
      ...stored.keys,
      for (final entry in removedEntries) entry.product.productId.value,
    };
    final memberships = <String, Set<String>>{};
    final textItems = <String, Object?>{};
    for (final doc in (await _owned(_collections, userId)).docs) {
      final members = _members(doc.data()).intersection(memberTargets);
      if (members.isNotEmpty) memberships[doc.id] = members;
      if (doc.id != listId) continue;
      final items = doc.data()['textItems'] as Map? ?? const {};
      for (final id in textItemIds) {
        if (items[id] != null) textItems[id] = items[id];
      }
    }

    // A product and its memberships share a batch, so a rejected batch cannot
    // leave dangling IDs.
    final parts = _parts(memberTargets, memberships);
    await _commit(
      userId,
      [
        for (final part in parts)
          [
            for (final MapEntry(:key, :value) in memberships.entries)
              if (value.any(part.contains))
                _remove(key, value.intersection(part)),
            for (final id in part)
              if (stored.containsKey(id))
                _ProductWrite((batch) => batch.delete(products.doc(id))),
          ],
        if (textItems.isNotEmpty)
          [
            _CollectionUpdate(
              listId!,
              fields: {
                for (final id in textItems.keys)
                  'textItems.$id': FieldValue.delete(),
              },
            ),
          ],
      ],
      onRejected,
      skipGone: true,
    );

    for (final entry in removedEntries) {
      await _entries!.deleteEntry(owner, entry.id);
    }

    Future<void> undo() async {
      final existing = await _existingCollections(userId);
      await _commit(
        userId,
        [
          for (final part in parts)
            [
              for (final id in part)
                if (stored.containsKey(id))
                  _ProductWrite(
                    (batch) => batch.set(products.doc(id), stored[id]!),
                  ),
              for (final MapEntry(:key, :value) in memberships.entries)
                if (existing.contains(key) && value.any(part.contains))
                  _union(key, value.intersection(part)),
            ],
          if (textItems.isNotEmpty && existing.contains(listId))
            [
              _CollectionUpdate(
                listId!,
                fields: {
                  for (final MapEntry(:key, :value) in textItems.entries)
                    'textItems.$key': value,
                },
              ),
            ],
        ],
        onRejected,
        skipGone: true,
      );
      for (final entry in removedEntries) {
        final restored =
            entry.locationId != null && !existing.contains(entry.locationId)
            ? InventoryEntry(
                id: entry.id,
                ownerId: entry.ownerId,
                product: entry.product,
                quantity: entry.quantity,
                expiryDate: entry.expiryDate,
                estimated: entry.estimated,
                estimatedFromHistory: entry.estimatedFromHistory,
                registeredAt: entry.registeredAt,
                locationId: null,
                notes: entry.notes,
                tags: entry.tags,
                legacyProductId: entry.legacyProductId,
              )
            : entry;
        await _entries!.restoreEntry(restored);
      }
    }

    final deletedIdentities = <String>{...stored.keys};
    for (final entry in removedEntries) {
      final legacyId = entry.legacyProductId;
      if (legacyId != null && deletedIdentities.contains(legacyId)) continue;
      deletedIdentities.add(entry.product.productId.value);
    }

    return (count: deletedIdentities.length + textItems.length, undo: undo);
  }
}
