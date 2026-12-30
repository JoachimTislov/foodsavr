/// The insights domain's public boundary (ADR 0013, #766).
///
/// Insights owns the activity feed and the waste and spend projections. It
/// owns no long-lived records and no collection of its own: the feed and the
/// projections are computed from the owner's history, and the expiring-soon
/// snapshot from the current inventory. The domain the caller names with an
/// [OwnerId] is the only state these reads carry.
library;

import 'package:contracts/domain_event.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/product_snapshot.dart';
import 'inventory.dart';

export 'src/history_insights_api.dart';

/// The kind of activity one history event represents in the feed.
enum ActivityKind {
  /// Stock was added (`stock.added`).
  added,

  /// Stock was consumed (`stock.consumed`).
  consumed,

  /// Stock was discarded (`stock.discarded`).
  discarded,

  /// A stock effect was reverted (`stock.effectReverted`).
  reverted,

  /// A list entry was bought (`list.itemBought`).
  bought,

  /// A buy was rejected and undone (`list.itemBuyRejected`).
  buyRejected,

  /// An opt-in observed purchase was recorded (`purchase.recorded`).
  purchaseObserved,
}

/// One line of the activity feed: a history event with the facts a feed
/// shows, and the event it came from.
final class ActivityFeedEntry {
  const ActivityFeedEntry({
    required this.eventId,
    required this.ownerId,
    required this.occurredAt,
    required this.kind,
    this.summaryName,
    required this.quantity,
    this.shortfall,
    required this.sourceEvent,
  });

  final String eventId;
  final OwnerId ownerId;
  final DateTime occurredAt;
  final ActivityKind kind;

  /// The product or store the entry summarizes, when it names one.
  final String? summaryName;

  /// The units the event carried, rounded to whole units.
  final int quantity;

  /// The units a reverted effect could not restore, for a revert only.
  final int? shortfall;

  /// The history event this entry shows, unchanged.
  final DomainEvent sourceEvent;

  @override
  String toString() =>
      'ActivityFeedEntry($eventId, $kind, quantity: $quantity, '
      'shortfall: $shortfall)';
}

/// The current inventory snapshot of what is expired or about to expire.
final class ExpiringSnapshot {
  const ExpiringSnapshot({
    required this.expired,
    required this.expiringSoon,
    required this.totalUnitsAtRisk,
    required this.windowDays,
    required this.asOf,
  });

  /// Dated, in-stock entries that expired before today, soonest first.
  final List<InventoryEntry> expired;

  /// Dated, in-stock entries that expire within the window, soonest first.
  final List<InventoryEntry> expiringSoon;

  /// The units of both lists together.
  final int totalUnitsAtRisk;

  /// How many days ahead `expiringSoon` reaches.
  final int windowDays;

  /// When the snapshot was taken.
  final DateTime asOf;

  @override
  String toString() =>
      'ExpiringSnapshot(expired: ${expired.length}, '
      'expiringSoon: ${expiringSoon.length}, units: $totalUnitsAtRisk)';
}

/// How much of what the owner used in a period was thrown away.
final class WasteProjection {
  const WasteProjection({
    required this.since,
    required this.until,
    required this.consumedUnits,
    required this.discardedUnits,
    required this.revertedShortfallUnits,
    required this.wasteRatio,
    required this.topDiscardedProducts,
  });

  final DateTime since;
  final DateTime until;

  /// Units consumed in the period.
  final int consumedUnits;

  /// Units discarded in the period.
  final int discardedUnits;

  /// Units a revert could not restore, because they were already gone.
  final int revertedShortfallUnits;

  /// `discardedUnits / (consumedUnits + discardedUnits)`, or `0.0` when
  /// nothing was used at all.
  final double wasteRatio;

  /// The discarded products of the period, most discarded first.
  final List<ProductWasteCount> topDiscardedProducts;

  @override
  String toString() =>
      'WasteProjection(consumed: $consumedUnits, discarded: $discardedUnits, '
      'ratio: $wasteRatio)';
}

/// How much of one product was thrown away, next to how much was used.
final class ProductWasteCount {
  const ProductWasteCount({
    required this.product,
    required this.discardedUnits,
    required this.consumedUnits,
  });

  final ProductSnapshot product;

  /// Units of the product discarded in the period.
  final int discardedUnits;

  /// Units of the product consumed in the period.
  final int consumedUnits;

  @override
  String toString() =>
      'ProductWasteCount($product, discarded: $discardedUnits, '
      'consumed: $consumedUnits)';
}

/// What the owner's recorded purchases add up to, by currency and store.
final class SpendProjection {
  const SpendProjection({
    required this.since,
    required this.until,
    required this.totalsByCurrency,
    required this.totalsByStore,
    required this.observedPurchaseCount,
  });

  final DateTime since;
  final DateTime until;

  /// Money spent per ISO 4217 currency code; lines without a currency or
  /// with a missing or negative price are left out.
  final Map<String, double> totalsByCurrency;

  /// Money spent per store, then per currency. Purchases without a known
  /// store still count in [totalsByCurrency] and [observedPurchaseCount],
  /// but not here.
  final Map<String, Map<String, double>> totalsByStore;

  /// How many observed purchases the projection covers.
  final int observedPurchaseCount;

  @override
  String toString() =>
      'SpendProjection(purchases: $observedPurchaseCount, '
      'currencies: ${totalsByCurrency.keys.toList()})';
}

/// Serves the owner's activity feed and waste and spend projections.
abstract interface class InsightsApi {
  /// The owner's activity, newest first, filtered by [since], [until],
  /// [kinds], and [limit].
  Future<List<ActivityFeedEntry>> getActivityFeed(
    OwnerId ownerId, {
    DateTime? since,
    DateTime? until,
    Set<ActivityKind>? kinds,
    int? limit,
  });

  /// The inventory entries that expired or expire within [windowDays].
  Future<ExpiringSnapshot> getExpiringSnapshot(
    OwnerId ownerId, {
    int windowDays = 7,
  });

  /// The waste of the period `[since, until]`, where `until` defaults to now.
  Future<WasteProjection> getWasteProjection(
    OwnerId ownerId, {
    required DateTime since,
    DateTime? until,
  });

  /// The spend of the period `[since, until]`, where `until` defaults to now.
  Future<SpendProjection> getSpendProjection(
    OwnerId ownerId, {
    required DateTime since,
    DateTime? until,
  });
}
