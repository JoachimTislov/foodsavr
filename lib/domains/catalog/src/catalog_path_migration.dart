import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../../../contracts/ids.dart';

/// What one owner's British→US catalog path migration did (#866).
final class CatalogPathMigrationReport {
  const CatalogPathMigrationReport({
    required this.copied,
    required this.skipped,
    required this.deleted,
    required this.fieldRewrites,
  });

  /// Personal registry docs copied from `catalogue` into `catalog`.
  final int copied;

  /// Docs that already existed under `catalog` and were left untouched.
  final int skipped;

  /// Docs removed from the legacy `catalogue` collection after a successful
  /// copy (or when the destination already held the same id).
  final int deleted;

  /// Inventory and shopping docs whose `catalogueId` field was rewritten to
  /// `catalogId`.
  final int fieldRewrites;

  @override
  String toString() =>
      'CatalogPathMigrationReport(copied: $copied, skipped: $skipped, '
      'deleted: $deleted, fieldRewrites: $fieldRewrites)';
}

/// Idempotent client migration of the personal registry collection path and
/// the `catalogueId` field (#866).
///
/// Existing alpha accounts keep their data: every document under
/// `owners/{ownerId}/catalogue` is copied to `owners/{ownerId}/catalog`
/// with the same id when the destination is missing, then deleted from the
/// legacy collection. Inventory and shopping documents that still carry
/// `catalogueId` are rewritten to `catalogId` in place.
///
/// A second run finds nothing under `catalogue` and no remaining
/// `catalogueId` fields, so it writes zero documents.
@injectable
class CatalogPathMigration {
  CatalogPathMigration(this._firestore);

  final FirebaseFirestore _firestore;

  static const int _maxBatchSize = 500;

  /// Legacy British collection name retained only for this migration.
  static const String legacyCollection = 'catalogue';

  /// Canonical US collection name after #866.
  static const String canonicalCollection = 'catalog';

  Future<CatalogPathMigrationReport> migrateOwner(OwnerId ownerId) async {
    final legacy = await _ownerCollection(ownerId, legacyCollection).get();
    final existing = await _existingIds(ownerId, canonicalCollection);

    final toCopy = <String, Map<String, dynamic>>{};
    final toDelete = <String>[];
    var skipped = 0;
    for (final doc in legacy.docs) {
      toDelete.add(doc.id);
      if (existing.contains(doc.id)) {
        skipped++;
        continue;
      }
      toCopy[doc.id] = Map<String, dynamic>.from(doc.data());
    }

    await _writeCopies(ownerId, toCopy);
    await _deleteLegacy(ownerId, toDelete);
    final fieldRewrites = await _rewriteCatalogIdFields(ownerId);

    return CatalogPathMigrationReport(
      copied: toCopy.length,
      skipped: skipped,
      deleted: toDelete.length,
      fieldRewrites: fieldRewrites,
    );
  }

  Future<Set<String>> _existingIds(OwnerId ownerId, String name) async {
    final snap = await _ownerCollection(ownerId, name).get();
    return {for (final doc in snap.docs) doc.id};
  }

  CollectionReference<Map<String, dynamic>> _ownerCollection(
    OwnerId ownerId,
    String name,
  ) => _firestore.collection('owners').doc(ownerId.value).collection(name);

  Future<void> _writeCopies(
    OwnerId ownerId,
    Map<String, Map<String, dynamic>> docs,
  ) async {
    if (docs.isEmpty) return;
    final collection = _ownerCollection(ownerId, canonicalCollection);
    var batch = _firestore.batch();
    var ops = 0;
    for (final entry in docs.entries) {
      batch.set(collection.doc(entry.key), entry.value);
      ops++;
      if (ops >= _maxBatchSize) {
        await batch.commit();
        batch = _firestore.batch();
        ops = 0;
      }
    }
    if (ops > 0) await batch.commit();
  }

  Future<void> _deleteLegacy(OwnerId ownerId, List<String> ids) async {
    if (ids.isEmpty) return;
    final collection = _ownerCollection(ownerId, legacyCollection);
    var batch = _firestore.batch();
    var ops = 0;
    for (final id in ids) {
      batch.delete(collection.doc(id));
      ops++;
      if (ops >= _maxBatchSize) {
        await batch.commit();
        batch = _firestore.batch();
        ops = 0;
      }
    }
    if (ops > 0) await batch.commit();
  }

  /// Rewrites `catalogueId` → `catalogId` on inventory and shopping docs.
  Future<int> _rewriteCatalogIdFields(OwnerId ownerId) async {
    var rewritten = 0;
    for (final name in const ['inventory', 'shopping']) {
      rewritten += await _rewriteCollectionFields(ownerId, name);
    }
    return rewritten;
  }

  Future<int> _rewriteCollectionFields(OwnerId ownerId, String name) async {
    final collection = _ownerCollection(ownerId, name);
    final snap = await collection.get();
    var batch = _firestore.batch();
    var ops = 0;
    var rewritten = 0;
    for (final doc in snap.docs) {
      final data = doc.data();
      if (!data.containsKey('catalogueId')) continue;
      final legacy = data['catalogueId'];
      final updates = <String, dynamic>{
        'catalogueId': FieldValue.delete(),
        if (legacy != null && !data.containsKey('catalogId'))
          'catalogId': legacy,
      };
      batch.update(doc.reference, updates);
      ops++;
      rewritten++;
      if (ops >= _maxBatchSize) {
        await batch.commit();
        batch = _firestore.batch();
        ops = 0;
      }
    }
    if (ops > 0) await batch.commit();
    return rewritten;
  }
}
