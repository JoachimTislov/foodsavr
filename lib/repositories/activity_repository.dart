import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../interfaces/i_activity_repository.dart';
import '../models/inbox_event.dart';

@LazySingleton(as: IActivityRepository)
class ActivityRepository implements IActivityRepository {
  final FirebaseFirestore _firestore;

  ActivityRepository(this._firestore);

  @override
  Future<InboxPage> page(
    String userId, {
    Object? cursor,
    int limit = 30,
  }) async {
    var query = _firestore
        .collection('owners')
        .doc(userId)
        .collection('rawEvents')
        .orderBy('receivedAt', descending: true)
        .limit(limit);
    // A document cursor keeps events of one batch, which share a timestamp,
    // from being skipped.
    if (cursor != null) {
      query = query.startAfterDocument(cursor as DocumentSnapshot);
    }
    final docs = (await query.get()).docs;
    return (
      events: [for (final doc in docs) _event(doc.data())],
      next: docs.length < limit ? null : docs.last,
    );
  }

  InboxEvent _event(Map<String, dynamic> data) => InboxEvent(
    id: data['id'] as String,
    source: data['source'] as String,
    receivedAt: (data['receivedAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
    occurredAt: (data['occurredAt'] as Timestamp).toDate(),
    payload: (data['payload'] as Map).cast<String, dynamic>(),
  );
}
