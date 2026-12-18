import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../../../contracts/ids.dart';
import '../../../platform/firestore/legacy_catalog_fallback.dart';
import '../../../platform/storage/domain_migration_markers.dart';
import '../../../platform/storage/local_key_value_store.dart';

/// What one owner's legacy shopping-list migration did (#712, D14).
final class ShoppingMigrationReport {
  const ShoppingMigrationReport({
    required this.collections,
    required this.entriesWritten,
    required this.entriesSkipped,
    required this.textEntries,
  });

  /// Legacy shopping-list collections the migration read.
  final int collections;

  /// Entry documents written; a second run writes none.
  final int entriesWritten;

  /// Planned entries that already existed and were left untouched.
  final int entriesSkipped;

  /// How many of the written entries were free-text items.
  final int textEntries;

  @override
  String toString() =>
      'ShoppingMigrationReport(collections: $collections, written: '
      '$entriesWritten, skipped: $entriesSkipped, text: $textEntries)';
}

/// The schema version the adapter's entry documents carry; mirrored here so
/// the migration does not import the adapter and the two files stay
/// cycle-free (the adapter reaches the migration, never the reverse).
const int _schemaVersion = 1;

/// The idempotent client migration of #712 (ADR 0013 D14).
///
/// Every legacy shopping-list `collections` document of the owner
/// (`userId == ownerId`, `type == 'shoppingList'`) becomes
/// `owners/{ownerId}/shopping` entries: each `productIds` member becomes a
/// product-backed entry embedding the referenced product's facts, and each
/// `textItems` member becomes a free-text entry with its typed name and
/// quantity. Raw Firestore maps are read directly; this file imports no
/// legacy model.
///
/// The entry ids are deterministic (`s-<collectionId>-<itemId>`), so
/// running [migrateOwner] again skips everything that already exists and
/// writes zero documents. Writes go out in `WriteBatch`es of at most 500
/// operations, the Firestore limit.
@injectable
class ShoppingLegacyMigration {
  ShoppingLegacyMigration(this._firestore, {LocalKeyValueStore? store})
    : _store = store;

  final FirebaseFirestore _firestore;
  final LocalKeyValueStore? _store;

  /// The prefix of a migrated entry id, before the legacy ids.
  static const String idPrefix = 's-';

  /// Maximum operations per batch (Firestore limit).
  static const int _maxBatchSize = 500;

  /// Migrates the owner's legacy shopping lists to entries.
  Future<ShoppingMigrationReport> migrateOwner(OwnerId ownerId) async {
    final lists = await _legacyLists(ownerId);
    final products = await _referencedProducts(lists);

    final planned = <String, Map<String, dynamic>>{};
    var textEntries = 0;
    for (final list in lists) {
      for (final productId
          in ((list.data()['productIds'] as List? ?? const [])
              .whereType<String>()
              .toSet())) {
        final entryId = '$idPrefix${list.id}-$productId';
        final product = products[productId];
        planned[entryId] = _entryDoc(
          ownerId: ownerId,
          entryId: entryId,
          listId: list.id,
          name: (product?['name'] as String?) ?? productId,
          quantity: 1,
          product: product,
        );
      }
      for (final item
          in (list.data()['textItems'] as Map? ?? const {}).entries) {
        final entryId = '$idPrefix${list.id}-${item.key}';
        final raw = item.value;
        final name = raw is Map ? raw['name'] as String? : null;
        final quantity = raw is Map ? (raw['quantity'] as num?)?.toInt() : 1;
        planned[entryId] = _entryDoc(
          ownerId: ownerId,
          entryId: entryId,
          listId: list.id,
          name: name ?? item.key,
          quantity: quantity == null || quantity < 1 ? 1 : quantity,
          legacyTextItemId: item.key,
        );
        textEntries++;
      }
    }

    final existing = await _existingEntryIds(ownerId);
    final toWrite = {
      for (final entry in planned.entries)
        if (!existing.contains(entry.key)) entry.key: entry.value,
    };
    await _writeInChunks(ownerId, toWrite);
    return ShoppingMigrationReport(
      collections: lists.length,
      entriesWritten: toWrite.length,
      entriesSkipped: planned.length - toWrite.length,
      textEntries: textEntries,
    );
  }

  /// The owner's legacy shopping-list collections, raw snapshots.
  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _legacyLists(
    OwnerId ownerId,
  ) async {
    final snap = await _firestore
        .collection('collections')
        .where('userId', isEqualTo: ownerId.value)
        .get();
    return [
      for (final doc in snap.docs)
        if (doc.data()['type'] == 'shoppingList') doc,
    ];
  }

  /// The products the lists reference, read by id: personal or global.
  Future<Map<String, Map<String, dynamic>>> _referencedProducts(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> lists,
  ) async {
    final ids = <String>{};
    for (final list in lists) {
      ids.addAll(
        (list.data()['productIds'] as List? ?? const []).whereType<String>(),
      );
    }
    final products = <String, Map<String, dynamic>>{};
    for (final id in ids) {
      final snap = await _firestore.collection('products').doc(id).get();
      if (snap.exists) products[id] = snap.data()!;
    }
    return products;
  }

  Future<Set<String>> _existingEntryIds(OwnerId ownerId) async {
    final snap = await _firestore
        .collection('owners')
        .doc(ownerId.value)
        .collection('shopping')
        .get();
    return {for (final doc in snap.docs) doc.id};
  }

  /// One migrated entry document (#712 AC 4): the list it belongs to, the
  /// product facts it embeds, or the typed name of a free-text item.
  Map<String, dynamic> _entryDoc({
    required OwnerId ownerId,
    required String entryId,
    required String listId,
    required String name,
    required int quantity,
    Map<String, dynamic>? product,
    String? legacyTextItemId,
  }) {
    final productId = product?['id'] as String?;
    final now = DateTime.now().toUtc().toIso8601String();
    return <String, dynamic>{
      'id': entryId,
      'ownerId': ownerId.value,
      'listId': listId,
      'name': name,
      'checked': false,
      'quantity': quantity < 1 ? 1 : quantity,
      'schemaVersion': _schemaVersion,
      if (productId != null) ...{
        'catalogId': productId,
        'legacyProductId': productId,
        'barcode': ?(product!['barcode'] as String?),
        'category': ?(product['category'] as String?),
        'unit': ?(product['unit'] as String?),
      },
      'legacyTextItemId': ?legacyTextItemId,
      'createdAt': now,
      'updatedAt': now,
    };
  }

  Future<void> _writeInChunks(
    OwnerId ownerId,
    Map<String, Map<String, dynamic>> docs,
  ) => withLegacyCatalogIdFallback((catalogIdKey) async {
    var batch = _firestore.batch();
    var ops = 0;
    final collection = _firestore
        .collection('owners')
        .doc(ownerId.value)
        .collection('shopping');
    for (final entry in docs.entries) {
      batch.set(
        collection.doc(entry.key),
        withCatalogIdKey(entry.value, catalogIdKey),
      );
      if (++ops >= _maxBatchSize) {
        await batch.commit();
        batch = _firestore.batch();
        ops = 0;
      }
    }
    if (ops > 0) await batch.commit();
  }, onLegacyWrite: () => clearCatalogPathMarker(_store, ownerId));
}
