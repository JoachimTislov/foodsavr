/// The paused-inventory outbox: schema, tracker, and the offline replay
/// (D8, ADR 0013).
///
/// While `inventory` is paused, a checked-off shopping entry does not hand
/// its units over yet. The buy waits at `owners/{ownerId}/pending/
/// {operationId}` as one create-only document — exactly the shape
/// `validPendingOperation` in `firestore.rules` allows, never updated after
/// it was created — and applies once when inventory resumes. Unchecking the
/// entry before that deletes the document; the cancel is the delete.
///
/// The [PendingOutboxTracker] remembers which owners have queued buys, so
/// [PendingOutboxSyncTask] — one of the `OfflineSyncTask` plugins — can
/// replay their outboxes when a connection returns. The tracker holds a
/// hint, not durable state: the pending documents are the outbox, so a
/// tracker that starts empty only delays the replay until the owner queues
/// another buy or a caller replays directly.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../../../contracts/domain_lifecycle.dart';
import '../../../contracts/ids.dart';
import '../../../contracts/stock_line.dart';
import '../../../platform/lifecycle/app_tasks.dart';
import '../api.dart';

/// Version of the pending-operation document shape.
const int pendingOperationSchemaVersion = 1;

/// The only kind of queued operation today: a buy that adds stock.
const String pendingOperationKindAdd = 'add';

/// The document of one queued buy, exactly the keys `validPendingOperation`
/// in `firestore.rules` allows: no more, no less.
///
/// Create-only: an existing document is never updated, so what was queued is
/// what applies. `createdAt` is the server's write time, which the rules
/// require to equal `request.time`.
Map<String, dynamic> pendingOperationDoc({
  required OperationId operationId,
  required OwnerId ownerId,
  required ListEntryId listEntryId,
  required List<StockLine> lines,
}) => {
  'operationId': operationId.value,
  'ownerId': ownerId.value,
  'listEntryId': listEntryId.value,
  'kind': pendingOperationKindAdd,
  'lines': [for (final line in lines) line.toJson()],
  'createdAt': FieldValue.serverTimestamp(),
  'schemaVersion': pendingOperationSchemaVersion,
};

/// The queued buy of one pending document.
PendingBuyOperation pendingOperationOf(
  OwnerId ownerId,
  DocumentSnapshot<Map<String, dynamic>> snap,
) {
  final data = snap.data()!;
  return PendingBuyOperation(
    operationId: OperationId(snap.id),
    ownerId: ownerId,
    listEntryId: ListEntryId(data['listEntryId'] as String),
    lines: StockLine.listFromJson(data['lines']),
    createdAt: (data['createdAt'] as Timestamp?)?.toDate().toUtc(),
  );
}

/// Remembers the owners that have queued buys, so the offline replay knows
/// whose outbox to drain.
///
/// Pure in-memory and shared by the shopping-lists adapter (which tracks on
/// queue) and [PendingOutboxSyncTask] (which clears on drain); a restart
/// starts it empty, and the pending documents stay the source of truth.
@lazySingleton
class PendingOutboxTracker {
  final Set<String> _owners = {};

  /// Records that [ownerId] has at least one queued buy.
  void track(OwnerId ownerId) => _owners.add(ownerId.value);

  /// Forgets [ownerId]; its outbox is empty again.
  void clear(OwnerId ownerId) => _owners.remove(ownerId.value);

  /// The owners that have queued buys, in tracking order.
  List<OwnerId> get owners => [for (final value in _owners) OwnerId(value)];

  /// Whether any owner has a queued buy.
  bool get hasTrackedOwners => _owners.isNotEmpty;
}

/// Replays the paused-inventory outbox whenever work piles up while offline
/// or paused: for each tracked owner, [PendingOutboxApi.replayPending]
/// applies the queued buys once, deletes their documents, and stops cleanly
/// while `inventory` is still paused.
///
/// The constructor never touches Firestore: the composition root eagerly
/// instantiates every `OfflineSyncTask` (`GetIt.findAll`), so the adapter is
/// reached lazily through the [PendingOutboxApi] binding at replay time.
@Named('shopping_lists_pending')
@LazySingleton(as: OfflineSyncTask)
class PendingOutboxSyncTask implements OfflineSyncTask {
  PendingOutboxSyncTask(this._outbox, this._tracker);

  final PendingOutboxApi _outbox;
  final PendingOutboxTracker _tracker;

  @override
  String get id => 'shopping_lists_pending';

  @override
  bool get hasPendingWork => _tracker.hasTrackedOwners;

  @override
  Future<void> sync() async {
    for (final owner in _tracker.owners) {
      // A still-paused inventory stops the replay; the owner stays tracked
      // for the next run. A paused owner's outbox may also have been drained
      // another way, which untracks it.
      try {
        await _outbox.replayPending(owner);
      } on DomainPausedException {
        continue;
      }
      if ((await _outbox.listPending(owner)).isEmpty) {
        _tracker.clear(owner);
      }
    }
  }
}
