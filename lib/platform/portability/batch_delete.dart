/// Chunked Firestore deletion helpers (D7 / B1, ADR 0013).
///
/// A `WriteBatch` holds at most 500 operations, so any number of documents
/// is deleted in chunks of at most that many, and a rerun after a failure
/// simply continues where it stopped.
library;

import 'package:cloud_firestore/cloud_firestore.dart';

/// A Firestore batch holds at most this many operations.
const int maxFirestoreBatchSize = 500;

void _validateChunkSize(int chunkSize) {
  if (chunkSize < 1 || chunkSize > maxFirestoreBatchSize) {
    throw ArgumentError.value(
      chunkSize,
      'chunkSize',
      'Must be between 1 and $maxFirestoreBatchSize (Firestore WriteBatch '
          'limit)',
    );
  }
}

/// Deletes every document in [refs], in committed batches of at most
/// [chunkSize] operations, returning how many documents were deleted.
///
/// Safe when [refs] is empty: no batch is created. Each chunk is committed
/// before the next is built, so a failure leaves the remaining references
/// deletable by a rerun.
Future<int> deleteReferencesInChunks(
  FirebaseFirestore firestore,
  Iterable<DocumentReference<Object?>> refs, {
  int chunkSize = maxFirestoreBatchSize,
}) async {
  _validateChunkSize(chunkSize);
  var deleted = 0;
  final pending = refs.toList();
  for (var start = 0; start < pending.length; start += chunkSize) {
    final chunk = pending.skip(start).take(chunkSize);
    final batch = firestore.batch();
    for (final ref in chunk) {
      batch.delete(ref);
    }
    await batch.commit();
    deleted += chunk.length;
  }
  return deleted;
}

/// Deletes every document of [collection], in pages of at most [chunkSize]
/// documents, returning how many documents were deleted.
///
/// The collection is read and deleted one page at a time, so neither a
/// single batch nor memory grows with the collection's size, however many
/// documents it holds. Returns 0 when the collection is empty.
Future<int> deleteCollectionInChunks(
  FirebaseFirestore firestore,
  CollectionReference<Map<String, dynamic>> collection, {
  int chunkSize = maxFirestoreBatchSize,
}) async {
  _validateChunkSize(chunkSize);
  var deleted = 0;
  while (true) {
    final snapshot = await collection.limit(chunkSize).get();
    if (snapshot.docs.isEmpty) return deleted;
    deleted += await deleteReferencesInChunks(firestore, [
      for (final doc in snapshot.docs) doc.reference,
    ], chunkSize: chunkSize);
  }
}
