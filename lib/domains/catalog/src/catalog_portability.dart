/// The catalog domain's part of export and erasure (D7 / B1, ADR 0013).
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../../../contracts/ids.dart';
import '../../../contracts/portability.dart';
import 'firestore_catalog_api.dart';

/// A Firestore batch holds at most this many operations, so erasure deletes
/// in chunks of at most 500 operations, whatever the registry size.
const maxErasureBatch = 500;

/// Contributes an owner's personal catalog to their data export.
@Named('catalog')
@LazySingleton(as: ExportContributor)
class CatalogExportContributor implements ExportContributor {
  CatalogExportContributor(this._firestore, {Logger? logger})
    : _logger = logger;

  final FirebaseFirestore _firestore;
  final Logger? _logger;

  @override
  Future<ExportSection> export(OwnerId ownerId) async {
    final snapshot = await _personal(ownerId).get();
    var malformed = 0;
    final entries = <Map<String, dynamic>>[];
    for (final doc in snapshot.docs) {
      final entry = FirestoreCatalogApi.parseEntry(doc, logger: _logger);
      if (entry == null) {
        malformed++;
        continue;
      }
      entries.add(FirestoreCatalogApi.personalJson(entry));
    }
    final candidates = <Map<String, dynamic>>[];
    for (final doc in (await _candidates(ownerId).get()).docs) {
      final candidate = FirestoreCatalogApi.parseCandidate(
        doc,
        logger: _logger,
      );
      if (candidate == null) {
        malformed++;
        continue;
      }
      candidates.add(FirestoreCatalogApi.candidateJson(candidate));
    }
    if (malformed > 0) {
      _logger?.w('Skipped $malformed malformed catalog documents');
    }
    return ExportSection(
      domain: 'catalog',
      data: {'entries': entries, 'candidates': candidates},
    );
  }

  CollectionReference<Map<String, dynamic>> _personal(OwnerId ownerId) =>
      _firestore.collection('owners').doc(ownerId.value).collection('catalog');

  CollectionReference<Map<String, dynamic>> _candidates(OwnerId ownerId) =>
      _firestore
          .collection('owners')
          .doc(ownerId.value)
          .collection('candidates');
}

/// Erases an owner's personal catalog, completely and repeatable.
@Named('catalog')
@LazySingleton(as: ErasureHandler)
class CatalogErasureHandler implements ErasureHandler {
  CatalogErasureHandler(this._firestore, {Logger? logger}) : _logger = logger;

  final FirebaseFirestore _firestore;
  final Logger? _logger;

  @override
  Future<void> erase(OwnerId ownerId) async {
    await _eraseCollection(ownerId, 'catalog');
    await _eraseCollection(ownerId, 'candidates');
  }

  Future<void> _eraseCollection(OwnerId ownerId, String name) async {
    final collection = _firestore
        .collection('owners')
        .doc(ownerId.value)
        .collection(name);
    // Deleting each chunk makes the next query return the next one, so the
    // loop erases any number of documents in <=500-operation batches, and a
    // rerun after a failure simply continues where it stopped.
    while (true) {
      final snapshot = await collection.limit(maxErasureBatch).get();
      if (snapshot.docs.isEmpty) return;
      final batch = _firestore.batch();
      for (final doc in snapshot.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
      _logger?.d('Erased ${snapshot.docs.length} catalog $name documents');
    }
  }
}
