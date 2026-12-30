/// Local pure-Dart [HistoryApi] adapter for offline/CLI runtimes.
library;

import 'package:contracts/domain_event.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/portability.dart';

import '../../history.dart';

/// Append-only local [HistoryApi] with idempotent `eventId` deduplication and
/// opt-in observed-purchase capture (D4, ADR 0013).
class LocalHistoryApi implements HistoryApi, ExportContributor, ErasureHandler {
  LocalHistoryApi({
    Iterable<DomainEvent> initialEvents = const [],
    Map<String, bool> initialPurchaseCapture = const {},
    Future<void> Function()? onChanged,
  }) : _onChanged = onChanged {
    for (final event in initialEvents) {
      if (_seenIds.add(event.eventId)) {
        _events.add(event);
      }
    }
    _purchaseCapture.addAll(initialPurchaseCapture);
  }

  final Future<void> Function()? _onChanged;
  final List<DomainEvent> _events = [];
  final Set<String> _seenIds = {};
  final Map<String, bool> _purchaseCapture = {};

  List<DomainEvent> exportEvents() => List.unmodifiable(_events);

  Map<String, bool> exportPurchaseCapture() =>
      Map.unmodifiable(_purchaseCapture);

  void clear() {
    _events.clear();
    _seenIds.clear();
    _purchaseCapture.clear();
  }

  @override
  Future<ExportSection> export(OwnerId ownerId) async {
    final events = await query(HistoryQuery(ownerId: ownerId));
    return ExportSection(
      domain: 'history',
      data: {
        'events': [for (final e in events) e.toJson()],
        'purchaseCaptureEnabled': await isPurchaseCaptureEnabled(ownerId),
      },
    );
  }

  @override
  Future<void> erase(OwnerId ownerId) async {
    final prevLen = _events.length;
    final removedIds = <String>{};
    _events.removeWhere((event) {
      if (event.ownerId == ownerId) {
        removedIds.add(event.eventId);
        return true;
      }
      return false;
    });
    _seenIds.removeAll(removedIds);
    final removedFlag = _purchaseCapture.remove(ownerId.value);
    if (_events.length != prevLen || removedFlag != null) {
      await _onChanged?.call();
    }
  }

  @override
  Future<void> record(DomainEvent event) async {
    if (_seenIds.contains(event.eventId)) return;
    if (event is PurchaseRecorded &&
        !(_purchaseCapture[event.ownerId.value] ?? false)) {
      return;
    }
    _seenIds.add(event.eventId);
    _events.add(event);
    await _onChanged?.call();
  }

  @override
  Future<List<DomainEvent>> query(HistoryQuery query) async {
    final sinceUtc = query.since?.toUtc();
    final untilUtc = query.until?.toUtc();
    final matched =
        _events
            .where((event) => event.ownerId == query.ownerId)
            .where(
              (event) =>
                  sinceUtc == null ||
                  !event.occurredAt.toUtc().isBefore(sinceUtc),
            )
            .where(
              (event) =>
                  untilUtc == null ||
                  !event.occurredAt.toUtc().isAfter(untilUtc),
            )
            .where(
              (event) =>
                  query.types == null || query.types!.contains(event.type),
            )
            .toList()
          ..sort((a, b) {
            final byTime = b.occurredAt.toUtc().compareTo(a.occurredAt.toUtc());
            return byTime != 0 ? byTime : a.eventId.compareTo(b.eventId);
          });
    if (query.limit == null) return matched;
    if (query.limit! <= 0) return const [];
    return matched.take(query.limit!).toList();
  }

  @override
  Future<bool> isPurchaseCaptureEnabled(OwnerId ownerId) async =>
      _purchaseCapture[ownerId.value] ?? false;

  @override
  Future<void> setPurchaseCaptureEnabled(OwnerId ownerId, bool enabled) async {
    _purchaseCapture[ownerId.value] = enabled;
    await _onChanged?.call();
  }
}
