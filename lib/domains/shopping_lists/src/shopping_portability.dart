import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../../../contracts/ids.dart';
import '../../../contracts/portability.dart';

/// The shopping-lists domain's part of an owner's export (D7 / B1, #712).
///
/// The adapter-private collections ship verbatim: the active entries in
/// `owners/{ownerId}/shopping` and the paused-inventory outbox in
/// `owners/{ownerId}/pending` (D8). The paths never leave this domain.
@Named('shopping_lists')
@LazySingleton(as: ExportContributor)
class ShoppingExportContributor implements ExportContributor {
  ShoppingExportContributor(this._firestore);

  final FirebaseFirestore _firestore;

  /// Maximum documents read per page.
  static const int _pageSize = 500;

  @override
  Future<ExportSection> export(OwnerId ownerId) async {
    final shopping = await _readAll(
      _firestore.collection('owners').doc(ownerId.value).collection('shopping'),
    );
    final pending = await _readAll(
      _firestore.collection('owners').doc(ownerId.value).collection('pending'),
    );
    return ExportSection(
      domain: 'shopping_lists',
      data: {'shopping': shopping, 'pending': pending},
    );
  }

  Future<List<Map<String, dynamic>>> _readAll(
    CollectionReference<Map<String, dynamic>> collection,
  ) async {
    final docs = <Map<String, dynamic>>[];
    QuerySnapshot<Map<String, dynamic>> snap = await collection
        .limit(_pageSize)
        .get();
    while (true) {
      for (final doc in snap.docs) {
        docs.add({'id': doc.id, ..._jsonSafeMap(doc.data())});
      }
      if (snap.docs.length < _pageSize) break;
      final last = snap.docs.last;
      snap = await collection.startAfterDocument(last).limit(_pageSize).get();
    }
    return docs;
  }

  Map<String, dynamic> _jsonSafeMap(Map<String, dynamic> source) => {
    for (final entry in source.entries) entry.key: _jsonSafeValue(entry.value),
  };

  Object? _jsonSafeValue(Object? value) => switch (value) {
    final Timestamp ts => ts.toDate().toUtc().toIso8601String(),
    final DateTime dt => dt.toUtc().toIso8601String(),
    final Map<Object?, Object?> map => {
      for (final entry in map.entries)
        entry.key.toString(): _jsonSafeValue(entry.value),
    },
    final List<Object?> list => [for (final item in list) _jsonSafeValue(item)],
    _ => value,
  };
}

/// Erases the shopping-lists domain's data of an owner (D7 / B1, #712).
///
/// Both collections go in `WriteBatch`es of at most 500 operations, so any
/// number of documents is erased, and a rerun after a failure erases what
/// is left and returns when nothing is.
@Named('shopping_lists')
@LazySingleton(as: ErasureHandler)
class ShoppingErasureHandler implements ErasureHandler {
  ShoppingErasureHandler(this._firestore);

  final FirebaseFirestore _firestore;

  /// Maximum operations per batch (Firestore limit).
  static const int _maxBatchSize = 500;

  @override
  Future<void> erase(OwnerId ownerId) {
    return Future.wait([
      _eraseCollection(
        _firestore
            .collection('owners')
            .doc(ownerId.value)
            .collection('shopping'),
      ),
      _eraseCollection(
        _firestore
            .collection('owners')
            .doc(ownerId.value)
            .collection('pending'),
      ),
    ]);
  }

  Future<void> _eraseCollection(
    CollectionReference<Map<String, dynamic>> collection,
  ) async {
    while (true) {
      final snap = await collection.limit(_maxBatchSize).get();
      if (snap.docs.isEmpty) return;
      final batch = _firestore.batch();
      for (final doc in snap.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
    }
  }
}
