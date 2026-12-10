/// The history domain's part of export and erasure (D7 / B1, ADR 0013).
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../../../contracts/domain_event.dart';
import '../../../contracts/ids.dart';
import '../../../contracts/portability.dart';
import '../../../platform/storage/local_key_value_store.dart';
import 'firestore_history_api.dart';
import 'firestore_opener.dart';

/// A Firestore batch holds at most this many operations, so erasure deletes
/// in chunks of at most 500 operations, whatever the log size.
const maxErasureBatch = 500;

/// Contributes an owner's history and capture setting to their data export.
@Named('history')
@LazySingleton(as: ExportContributor)
class HistoryExportContributor implements ExportContributor {
  HistoryExportContributor(this._firestore, this._store, {Logger? logger})
    : _logger = logger;

  final FirestoreOpener _firestore;
  final LocalKeyValueStore _store;
  final Logger? _logger;

  @override
  Future<ExportSection> export(OwnerId ownerId) async {
    // Same single-field ordering the query uses, so an export reads newest
    // first like the log it came from.
    final snapshot = await _history(
      ownerId,
    ).orderBy('occurredAt', descending: true).get();
    var malformed = 0;
    final events = <Map<String, dynamic>>[];
    for (final doc in snapshot.docs) {
      try {
        events.add(DomainEvent.fromJson(doc.data()).toJson());
      } on Object {
        malformed++;
      }
    }
    if (malformed > 0) {
      _logger?.w('Skipped $malformed malformed history documents');
    }
    final capture = captureScope(_store, ownerId);
    return ExportSection(
      domain: 'history',
      data: {
        'events': events,
        'purchaseCaptureEnabled':
            await capture.getBool(purchaseCaptureKey) ?? false,
      },
    );
  }

  CollectionReference<Map<String, dynamic>> _history(OwnerId ownerId) =>
      _firestore()
          .collection('owners')
          .doc(ownerId.value)
          .collection('history');
}

/// Erases an owner's history and local capture setting, completely and
/// repeatable.
@Named('history')
@LazySingleton(as: ErasureHandler)
class HistoryErasureHandler implements ErasureHandler {
  HistoryErasureHandler(this._firestore, this._store, {Logger? logger})
    : _logger = logger;

  final FirestoreOpener _firestore;
  final LocalKeyValueStore _store;
  final Logger? _logger;

  @override
  Future<void> erase(OwnerId ownerId) async {
    final collection = _history(ownerId);
    // Deleting each chunk makes the next query return the next one, so the
    // loop erases any number of events in <=500-operation batches, and a
    // rerun after a failure simply continues where it stopped.
    while (true) {
      final snapshot = await collection.limit(maxErasureBatch).get();
      if (snapshot.docs.isEmpty) break;
      final batch = _firestore().batch();
      for (final doc in snapshot.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
      _logger?.d('Erased ${snapshot.docs.length} history documents');
    }
    await captureScope(_store, ownerId).clear();
  }

  CollectionReference<Map<String, dynamic>> _history(OwnerId ownerId) =>
      _firestore()
          .collection('owners')
          .doc(ownerId.value)
          .collection('history');
}
