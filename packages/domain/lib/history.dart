/// The history domain's public boundary (ADR 0013, #766).
///
/// History is the passive, append-only log of what happened: it records the
/// `DomainEvent`s other domains publish on the platform bus and never changes
/// stock or lists itself. Producers never import this domain; the subscriber
/// in `src/` hangs off the bus and hands every event to [HistoryApi.record].
library;

import 'package:contracts/domain_event.dart';
import 'package:contracts/ids.dart';

export 'src/history_event_subscriber.dart';

/// One query over an owner's history.
///
/// The adapter orders by `occurredAt` only and filters [types] in Dart
/// (ADR 0013), so no composite index is ever needed.
final class HistoryQuery {
  const HistoryQuery({
    required this.ownerId,
    this.since,
    this.until,
    this.types,
    this.limit,
  });

  /// The owner whose history is read.
  final OwnerId ownerId;

  /// Events at or after this instant, when given.
  final DateTime? since;

  /// Events at or before this instant, when given.
  final DateTime? until;

  /// Only these event types, when given; every type otherwise.
  final Set<String>? types;

  /// At most this many events, applied after the [types] filter.
  final int? limit;

  @override
  String toString() =>
      'HistoryQuery($ownerId, since: $since, until: $until, '
      'types: $types, limit: $limit)';
}

/// Records and reads an owner's history.
abstract interface class HistoryApi {
  /// Appends [event] to its owner's history.
  ///
  /// Recording the same `eventId` twice is a no-op the second time: a fact
  /// never changes. An observed purchase ([PurchaseRecorded]) is recorded only
  /// while capture is enabled for its owner (D4).
  Future<void> record(DomainEvent event);

  /// The events of [query]'s owner, newest first, filtered by `since`,
  /// `until`, `types` and `limit`.
  Future<List<DomainEvent>> query(HistoryQuery query);

  /// Whether observed purchases are captured for [ownerId]; `false` until the
  /// owner opts in (D4).
  Future<bool> isPurchaseCaptureEnabled(OwnerId ownerId);

  /// Turns observed-purchase capture for [ownerId] on or off (D4).
  Future<void> setPurchaseCaptureEnabled(OwnerId ownerId, bool enabled);
}
