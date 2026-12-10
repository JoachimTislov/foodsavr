/// Shared fakes for the history domain, for the tests of other domains.
library;

import '../../contracts/domain_event.dart';
import '../../contracts/ids.dart';
import 'api.dart';

/// An in-memory [HistoryApi] for tests.
class FakeHistoryApi implements HistoryApi {
  /// The recorded events, in record order.
  final List<DomainEvent> recorded = [];

  /// The event ids whose second record was skipped as a duplicate.
  final List<String> duplicateSkips = [];

  /// The [PurchaseRecorded] events dropped while capture was disabled.
  final List<PurchaseRecorded> droppedPurchases = [];

  /// The capture switch per owner, `false` until a test turns it on.
  final Map<String, bool> purchaseCapture = {};

  @override
  Future<void> record(DomainEvent event) async {
    if (recorded.any((recorded) => recorded.eventId == event.eventId)) {
      duplicateSkips.add(event.eventId);
      return;
    }
    if (event is PurchaseRecorded &&
        !(purchaseCapture[event.ownerId.value] ?? false)) {
      droppedPurchases.add(event);
      return;
    }
    recorded.add(event);
  }

  @override
  Future<List<DomainEvent>> query(HistoryQuery query) async {
    final events =
        recorded
            .where((event) => event.ownerId == query.ownerId)
            .where(
              (event) =>
                  query.since == null ||
                  !event.occurredAt.isBefore(query.since!.toUtc()),
            )
            .where(
              (event) =>
                  query.until == null ||
                  !event.occurredAt.isAfter(query.until!.toUtc()),
            )
            .where(
              (event) =>
                  query.types == null || query.types!.contains(event.type),
            )
            .toList()
          ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return query.limit == null ? events : events.take(query.limit!).toList();
  }

  @override
  Future<bool> isPurchaseCaptureEnabled(OwnerId ownerId) async =>
      purchaseCapture[ownerId.value] ?? false;

  @override
  Future<void> setPurchaseCaptureEnabled(OwnerId ownerId, bool enabled) async {
    purchaseCapture[ownerId.value] = enabled;
  }
}

/// A [HistoryApi] whose every call throws, to prove callers stay isolated.
class ThrowingHistoryApi implements HistoryApi {
  @override
  Future<void> record(DomainEvent event) async {
    throw StateError('history is unavailable');
  }

  @override
  Future<List<DomainEvent>> query(HistoryQuery query) async {
    throw StateError('history is unavailable');
  }

  @override
  Future<bool> isPurchaseCaptureEnabled(OwnerId ownerId) async {
    throw StateError('history is unavailable');
  }

  @override
  Future<void> setPurchaseCaptureEnabled(OwnerId ownerId, bool enabled) async {
    throw StateError('history is unavailable');
  }
}
