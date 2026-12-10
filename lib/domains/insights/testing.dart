/// Shared fakes for the insights domain, for the tests of other domains.
library;

import '../../contracts/ids.dart';
import 'api.dart';

/// An in-memory [InsightsApi] for tests.
///
/// Every call is recorded, and every answer comes from the canned fields,
/// so a caller's tests run without history or inventory.
class FakeInsightsApi implements InsightsApi {
  /// The answers of [InsightsApi.getActivityFeed], by owner id.
  final Map<String, List<ActivityFeedEntry>> feedByOwner = {};

  /// The answers of [InsightsApi.getExpiringSnapshot], by owner id.
  final Map<String, ExpiringSnapshot> expiringByOwner = {};

  /// The answers of [InsightsApi.getWasteProjection], by owner id.
  final Map<String, WasteProjection> wasteByOwner = {};

  /// The answers of [InsightsApi.getSpendProjection], by owner id.
  final Map<String, SpendProjection> spendByOwner = {};

  /// Every activity-feed read, as `(owner, since, until, kinds, limit)`.
  final List<(OwnerId, DateTime?, DateTime?, Set<ActivityKind>?, int?)>
  feedCalls = [];

  /// Every expiring-snapshot read, as `(owner, windowDays)`.
  final List<(OwnerId, int)> expiringCalls = [];

  /// Every waste-projection read, as `(owner, since, until)`.
  final List<(OwnerId, DateTime, DateTime?)> wasteCalls = [];

  /// Every spend-projection read, as `(owner, since, until)`.
  final List<(OwnerId, DateTime, DateTime?)> spendCalls = [];

  @override
  Future<List<ActivityFeedEntry>> getActivityFeed(
    OwnerId ownerId, {
    DateTime? since,
    DateTime? until,
    Set<ActivityKind>? kinds,
    int? limit,
  }) async {
    feedCalls.add((ownerId, since, until, kinds, limit));
    final entries = feedByOwner[ownerId.value] ?? const [];
    return entries.take(limit ?? entries.length).toList();
  }

  @override
  Future<ExpiringSnapshot> getExpiringSnapshot(
    OwnerId ownerId, {
    int windowDays = 7,
  }) async {
    expiringCalls.add((ownerId, windowDays));
    return expiringByOwner[ownerId.value] ??
        ExpiringSnapshot(
          expired: const [],
          expiringSoon: const [],
          totalUnitsAtRisk: 0,
          windowDays: windowDays,
          asOf: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        );
  }

  @override
  Future<WasteProjection> getWasteProjection(
    OwnerId ownerId, {
    required DateTime since,
    DateTime? until,
  }) async {
    wasteCalls.add((ownerId, since, until));
    return wasteByOwner[ownerId.value] ??
        WasteProjection(
          since: since,
          until: until ?? since,
          consumedUnits: 0,
          discardedUnits: 0,
          revertedShortfallUnits: 0,
          wasteRatio: 0,
          topDiscardedProducts: const [],
        );
  }

  @override
  Future<SpendProjection> getSpendProjection(
    OwnerId ownerId, {
    required DateTime since,
    DateTime? until,
  }) async {
    spendCalls.add((ownerId, since, until));
    return spendByOwner[ownerId.value] ??
        SpendProjection(
          since: since,
          until: until ?? since,
          totalsByCurrency: const {},
          totalsByStore: const {},
          observedPurchaseCount: 0,
        );
  }
}
