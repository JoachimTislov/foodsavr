import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../../../contracts/ids.dart';
import '../../../platform/firestore/legacy_catalog_fallback.dart';
import '../../../platform/storage/domain_migration_markers.dart';
import '../../../platform/storage/local_key_value_store.dart';

/// What one owner's legacy-to-entries migration did (#712, D14).
final class InventoryMigrationReport {
  const InventoryMigrationReport({
    required this.products,
    required this.entriesWritten,
    required this.entriesSkipped,
    required this.collections,
  });

  /// Legacy personal products the migration read.
  final int products;

  /// Entry documents written; a second run writes none.
  final int entriesWritten;

  /// Planned entries that already existed and were left untouched.
  final int entriesSkipped;

  /// Legacy inventory collections whose membership became locations.
  final int collections;

  @override
  String toString() =>
      'InventoryMigrationReport(products: $products, written: '
      '$entriesWritten, skipped: $entriesSkipped, collections: $collections)';
}

/// The schema version the adapter's entry documents carry; mirrored here so
/// the migration does not import the adapter and the two files stay
/// cycle-free (the adapter reaches the migration, never the reverse).
const int _schemaVersion = 1;

/// The idempotent client migration of #712 (ADR 0013 D14).
///
/// Existing development and alpha accounts keep their data: every legacy
/// `products` document of the owner (`userId == ownerId`, personal, not
/// global) becomes one `owners/{ownerId}/inventory` entry per batch — the
/// undated quantity and every expiry entry each get their own independent
/// entry — and the inventory `collections` the product belongs to become
/// the entry's location. Raw Firestore maps are read directly; this file
/// imports no legacy model.
///
/// The entry ids are deterministic (`m-<productId>-<batch>`), so running
/// [migrateOwner] again skips everything that already exists and writes
/// zero documents. Writes go out in `WriteBatch`es of at most 500
/// operations, the Firestore limit.
@injectable
class InventoryLegacyMigration {
  InventoryLegacyMigration(this._firestore, {LocalKeyValueStore? store})
    : _store = store;

  final FirebaseFirestore _firestore;
  final LocalKeyValueStore? _store;

  /// The prefix of a migrated entry id, before the legacy product id.
  static const String idPrefix = 'm-';

  /// Maximum operations per batch (Firestore limit).
  static const int _maxBatchSize = 500;

  /// Migrates the owner's legacy products and collections to entries.
  Future<InventoryMigrationReport> migrateOwner(OwnerId ownerId) async {
    final (locationOfProduct, collections) = await _locationsByProduct(ownerId);
    final products = await _legacyProducts(ownerId);

    final planned = <String, Map<String, dynamic>>{};
    for (final product in products) {
      final productId = product['id'] as String?;
      if (productId == null || productId.isEmpty) continue;
      for (final batch in _batchesOf(product)) {
        final entryId = '$idPrefix$productId-${batch.suffix}';
        planned[entryId] = _entryDoc(
          ownerId: ownerId,
          entryId: entryId,
          productId: productId,
          product: product,
          quantity: batch.quantity,
          expiryDate: batch.expiryDate,
          locationId: locationOfProduct[productId],
        );
      }
    }

    final existing = await _existingEntryIds(ownerId);
    final toWrite = {
      for (final entry in planned.entries)
        if (!existing.contains(entry.key)) entry.key: entry.value,
    };
    await _writeInChunks(ownerId, toWrite);
    return InventoryMigrationReport(
      products: products.length,
      entriesWritten: toWrite.length,
      entriesSkipped: planned.length - toWrite.length,
      collections: collections,
    );
  }

  /// The owner's legacy personal products, raw maps.
  Future<List<Map<String, dynamic>>> _legacyProducts(OwnerId ownerId) async {
    final snap = await _firestore
        .collection('products')
        .where('userId', isEqualTo: ownerId.value)
        .get();
    return [
      for (final doc in snap.docs)
        if (doc.data()['isGlobal'] != true) doc.data(),
    ];
  }

  /// The legacy inventory collections' membership, as a product's
  /// location, with the collections' count.
  ///
  /// A legacy inventory `collections` document names the storage place its
  /// products live in; the first collection (in document order) that lists
  /// a product becomes that product's entries' location. Shopping lists
  /// (`type == 'shoppingList'`) are another domain's data (#712 S1b).
  Future<(Map<String, String>, int)> _locationsByProduct(
    OwnerId ownerId,
  ) async {
    final snap = await _firestore
        .collection('collections')
        .where('userId', isEqualTo: ownerId.value)
        .get();
    final locationOfProduct = <String, String>{};
    var inventoryCollections = 0;
    for (final doc in snap.docs) {
      final data = doc.data();
      final type = data['type'] as String? ?? 'inventory';
      if (type == 'shoppingList') continue;
      inventoryCollections++;
      for (final productId
          in (data['productIds'] as List? ?? const []).whereType<String>()) {
        locationOfProduct.putIfAbsent(productId, () => doc.id);
      }
    }
    return (locationOfProduct, inventoryCollections);
  }

  Future<Set<String>> _existingEntryIds(OwnerId ownerId) async {
    final snap = await _firestore
        .collection('owners')
        .doc(ownerId.value)
        .collection('inventory')
        .get();
    return {for (final doc in snap.docs) doc.id};
  }

  /// The batches of one legacy product: its undated pool and its expiries.
  ///
  /// The [Batch.suffix] is what the deterministic entry id ends with: `x`
  /// for the undated pool, and the expiry's index in the legacy list for a
  /// dated batch, so the ids stay stable while the undated pool changes.
  List<Batch> _batchesOf(Map<String, dynamic> product) {
    final batches = <Batch>[];
    final undated = (product['nonExpiringQuantity'] as num?)?.toInt() ?? 0;
    if (undated > 0) {
      batches.add((suffix: 'x', quantity: undated, expiryDate: null));
    }
    final expiries = (product['expiries'] as List? ?? const []);
    for (var i = 0; i < expiries.length; i++) {
      final raw = expiries[i];
      if (raw is! Map) continue;
      final quantity = (raw['quantity'] as num?)?.toInt() ?? 0;
      final expiry = _parseDate(raw['expirationDate']);
      if (quantity > 0 && expiry != null) {
        batches.add((suffix: '$i', quantity: quantity, expiryDate: expiry));
      }
    }
    return batches;
  }

  /// One migrated entry document, preserving every detail the legacy
  /// product carried (#712 AC 4).
  Map<String, dynamic> _entryDoc({
    required OwnerId ownerId,
    required String entryId,
    required String productId,
    required Map<String, dynamic> product,
    required int quantity,
    required DateTime? expiryDate,
    required String? locationId,
  }) {
    final now = DateTime.now().toUtc().toIso8601String();
    return <String, dynamic>{
      'id': entryId,
      'ownerId': ownerId.value,
      'name': product['name'] as String? ?? productId,
      'quantity': quantity,
      'schemaVersion': _schemaVersion,
      'catalogId': productId,
      'legacyProductId': productId,
      'barcode': ?(product['barcode'] as String?),
      'category': ?(product['category'] as String?),
      'unit': ?(product['unit'] as String?),
      'locationId': ?locationId,
      'expiryDate': ?(expiryDate?.toUtc().toIso8601String()),
      'notes': ?(product['description'] as String?),
      'tags': [
        for (final tag in product['tags'] as List? ?? const [])
          if (tag is String) tag,
      ],
      'createdAt': (_parseDate(product['createdAt']) ?? _parseIso(now))!
          .toIso8601String(),
      'updatedAt': (_parseDate(product['updatedAt']) ?? _parseIso(now))!
          .toIso8601String(),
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
        .collection('inventory');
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

DateTime? _parseDate(Object? value) => switch (value) {
  Timestamp t => t.toDate().toUtc(),
  DateTime d => d.toUtc(),
  String s => DateTime.tryParse(s)?.toUtc(),
  _ => null,
};

DateTime? _parseIso(String iso) => DateTime.tryParse(iso)?.toUtc();

/// One migrated batch of one legacy product: its deterministic id suffix,
/// its quantity, and when it expires.
typedef Batch = ({String suffix, int quantity, DateTime? expiryDate});
