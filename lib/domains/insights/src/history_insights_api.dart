/// The [InsightsApi] adapter that reads history and the current inventory
/// (ADR 0013, #766).
///
/// Insights owns no records: the activity feed and the waste projection come
/// from the owner's history through `HistoryApi`'s single-field `occurredAt`
/// query, the expiring snapshot from the current inventory entries, and the
/// spend projection from the recorded observed purchases. Nothing is cached
/// and nothing is written.
library;

import 'package:clock/clock.dart';
import 'package:injectable/injectable.dart';

import '../../../contracts/domain_event.dart';
import '../../../contracts/ids.dart';
import '../../../contracts/product_snapshot.dart';
import '../../../contracts/stock_line.dart';
import '../../history/api.dart';
import '../../inventory/api.dart';
import '../api.dart';

/// The history event type each [ActivityKind] reads.
const Map<ActivityKind, String> _activityTypes = {
  ActivityKind.added: 'stock.added',
  ActivityKind.consumed: 'stock.consumed',
  ActivityKind.discarded: 'stock.discarded',
  ActivityKind.reverted: 'stock.effectReverted',
  ActivityKind.bought: 'list.itemBought',
  ActivityKind.buyRejected: 'list.itemBuyRejected',
  ActivityKind.purchaseObserved: 'purchase.recorded',
};

/// Computes the activity feed and the waste, spend, and expiring snapshots.
@LazySingleton(as: InsightsApi)
class HistoryInsightsApi implements InsightsApi {
  HistoryInsightsApi(this._history, this._inventory, {Clock? clock})
    : _clock = clock ?? const Clock();

  final HistoryApi _history;
  final InventoryEntryApi _inventory;
  final Clock _clock;

  @override
  Future<List<ActivityFeedEntry>> getActivityFeed(
    OwnerId ownerId, {
    DateTime? since,
    DateTime? until,
    Set<ActivityKind>? kinds,
    int? limit,
  }) async {
    final types = kinds == null
        ? null
        : {for (final kind in kinds) _activityTypes[kind]!};
    final events = await _history.query(
      HistoryQuery(
        ownerId: ownerId,
        since: since,
        until: until,
        types: types,
        limit: limit,
      ),
    );
    final entries = [for (final event in events) _entryOf(event)]
      // The query answers newest first; the sort keeps that order
      // deterministic even for two events at the same instant.
      ..sort((a, b) {
        final byTime = b.occurredAt.compareTo(a.occurredAt);
        if (byTime != 0) return byTime;
        return a.eventId.compareTo(b.eventId);
      });
    return entries;
  }

  ActivityFeedEntry _entryOf(DomainEvent event) {
    switch (event) {
      case StockAdded(:final lines):
        return ActivityFeedEntry(
          eventId: event.eventId,
          ownerId: event.ownerId,
          occurredAt: event.occurredAt,
          kind: ActivityKind.added,
          summaryName: _firstName(lines),
          quantity: _sumUnits(lines),
          sourceEvent: event,
        );
      case StockConsumed(:final lines):
        return ActivityFeedEntry(
          eventId: event.eventId,
          ownerId: event.ownerId,
          occurredAt: event.occurredAt,
          kind: ActivityKind.consumed,
          summaryName: _firstName(lines),
          quantity: _sumUnits(lines),
          sourceEvent: event,
        );
      case StockDiscarded(:final lines):
        return ActivityFeedEntry(
          eventId: event.eventId,
          ownerId: event.ownerId,
          occurredAt: event.occurredAt,
          kind: ActivityKind.discarded,
          summaryName: _firstName(lines),
          quantity: _sumUnits(lines),
          sourceEvent: event,
        );
      case StockEffectReverted(:final shortfall):
        return ActivityFeedEntry(
          eventId: event.eventId,
          ownerId: event.ownerId,
          occurredAt: event.occurredAt,
          kind: ActivityKind.reverted,
          quantity: 0,
          shortfall: shortfall,
          sourceEvent: event,
        );
      case ItemBought(:final line):
        return ActivityFeedEntry(
          eventId: event.eventId,
          ownerId: event.ownerId,
          occurredAt: event.occurredAt,
          kind: ActivityKind.bought,
          summaryName: line.product.name,
          quantity: line.quantity.round(),
          sourceEvent: event,
        );
      case ItemBuyRejected(:final line):
        return ActivityFeedEntry(
          eventId: event.eventId,
          ownerId: event.ownerId,
          occurredAt: event.occurredAt,
          kind: ActivityKind.buyRejected,
          summaryName: line.product.name,
          quantity: line.quantity.round(),
          sourceEvent: event,
        );
      case PurchaseRecorded(:final observation):
        return ActivityFeedEntry(
          eventId: event.eventId,
          ownerId: event.ownerId,
          occurredAt: event.occurredAt,
          kind: ActivityKind.purchaseObserved,
          summaryName: observation.store,
          quantity: observation.items
              .fold<double>(0, (total, item) => total + item.quantity)
              .round(),
          sourceEvent: event,
        );
    }
  }

  String? _firstName(Iterable<StockLine> lines) {
    for (final line in lines) {
      if (line.product.name.isNotEmpty) return line.product.name;
      break;
    }
    return null;
  }

  int _sumUnits(Iterable<StockLine> lines) =>
      lines.fold<double>(0, (total, line) => total + line.quantity).round();

  @override
  Future<ExpiringSnapshot> getExpiringSnapshot(
    OwnerId ownerId, {
    int windowDays = 7,
  }) async {
    final now = _clock.now().toUtc();
    final startOfToday = DateTime.utc(now.year, now.month, now.day);
    final windowEndExclusive = startOfToday.add(Duration(days: windowDays + 1));

    final entries = await _inventory.listEntries(ownerId);
    final dated =
        entries
            .where((entry) => entry.quantity > 0 && entry.expiryDate != null)
            .map((entry) => (entry, entry.expiryDate!.toUtc()))
            .toList()
          // Soonest first, and a same-day tie by entry id, so the order is
          // deterministic.
          ..sort((a, b) {
            final byDate = a.$2.compareTo(b.$2);
            if (byDate != 0) return byDate;
            return a.$1.id.value.compareTo(b.$1.id.value);
          });

    final expired = [
      for (final (entry, at) in dated)
        if (at.isBefore(startOfToday)) entry,
    ];
    final expiringSoon = [
      for (final (entry, at) in dated)
        if (!at.isBefore(startOfToday) && at.isBefore(windowEndExclusive))
          entry,
    ];
    final unitsAtRisk = [
      ...expired,
      ...expiringSoon,
    ].fold<int>(0, (total, entry) => total + entry.quantity);

    return ExpiringSnapshot(
      expired: expired,
      expiringSoon: expiringSoon,
      totalUnitsAtRisk: unitsAtRisk,
      windowDays: windowDays,
      asOf: now,
    );
  }

  @override
  Future<WasteProjection> getWasteProjection(
    OwnerId ownerId, {
    required DateTime since,
    DateTime? until,
  }) async {
    final untilAt = until?.toUtc() ?? _clock.now().toUtc();
    final events = await _history.query(
      HistoryQuery(
        ownerId: ownerId,
        since: since,
        until: untilAt,
        types: const {
          'stock.consumed',
          'stock.discarded',
          'stock.effectReverted',
        },
      ),
    );

    var consumedUnits = 0;
    var discardedUnits = 0;
    var revertedShortfallUnits = 0;
    final revertedShortfalls = <(StockEffectKind, OperationId), int>{};
    for (final event in events) {
      if (event is StockEffectReverted) {
        revertedShortfallUnits += event.shortfall;
        final key = (event.effect, event.operationId);
        final existing = revertedShortfalls[key];
        if (existing == null || event.shortfall < existing) {
          revertedShortfalls[key] = event.shortfall;
        }
      }
    }

    final perProduct = <ProductId, _ProductUse>{};
    void applyLines({
      required List<StockLine> lines,
      required StockEffectKind effect,
      required OperationId operationId,
      required bool isDiscard,
    }) {
      final lineUnits = [for (final line in lines) line.quantity.round()];
      final totalUnits = lineUnits.fold<int>(0, (sum, units) => sum + units);
      final shortfall = revertedShortfalls[(effect, operationId)];
      var remaining = shortfall?.clamp(0, totalUnits < 0 ? 0 : totalUnits);
      for (var i = 0; i < lines.length; i++) {
        final rawUnits = lineUnits[i];
        final units = switch (remaining) {
          null => rawUnits,
          final left when left <= 0 => 0,
          final left => rawUnits <= left ? rawUnits : left,
        };
        if (remaining != null) {
          remaining -= units;
        }
        if (units == 0) continue;
        final product = lines[i].product;
        if (isDiscard) {
          discardedUnits += units;
          _useOf(perProduct, product).discardedUnits += units;
        } else {
          consumedUnits += units;
          _useOf(perProduct, product).consumedUnits += units;
        }
      }
    }

    for (final event in events) {
      switch (event) {
        case StockConsumed(:final operationId, :final lines):
          applyLines(
            lines: lines,
            effect: StockEffectKind.consume,
            operationId: operationId,
            isDiscard: false,
          );
        case StockDiscarded(:final operationId, :final lines):
          applyLines(
            lines: lines,
            effect: StockEffectKind.discard,
            operationId: operationId,
            isDiscard: true,
          );
        case StockEffectReverted() ||
            StockAdded() ||
            ItemBought() ||
            ItemBuyRejected() ||
            PurchaseRecorded():
          break;
      }
    }

    final used = consumedUnits + discardedUnits;
    final top =
        [
          for (final use in perProduct.values)
            if (use.discardedUnits > 0)
              ProductWasteCount(
                product: use.snapshot,
                discardedUnits: use.discardedUnits,
                consumedUnits: use.consumedUnits,
              ),
        ]..sort((a, b) {
          final byDiscarded = b.discardedUnits.compareTo(a.discardedUnits);
          if (byDiscarded != 0) return byDiscarded;
          final byName = a.product.name.compareTo(b.product.name);
          if (byName != 0) return byName;
          return a.product.productId.value.compareTo(b.product.productId.value);
        });

    return WasteProjection(
      since: since.toUtc(),
      until: untilAt,
      consumedUnits: consumedUnits,
      discardedUnits: discardedUnits,
      revertedShortfallUnits: revertedShortfallUnits,
      wasteRatio: used == 0 ? 0.0 : discardedUnits / used,
      topDiscardedProducts: top,
    );
  }

  @override
  Future<SpendProjection> getSpendProjection(
    OwnerId ownerId, {
    required DateTime since,
    DateTime? until,
  }) async {
    final untilAt = until?.toUtc() ?? _clock.now().toUtc();
    final events = await _history.query(
      HistoryQuery(
        ownerId: ownerId,
        since: since,
        until: untilAt,
        types: const {'purchase.recorded'},
      ),
    );

    var observedPurchaseCount = 0;
    final totalsByCurrency = <String, double>{};
    final totalsByStore = <String, Map<String, double>>{};
    for (final event in events) {
      if (event is! PurchaseRecorded) continue;
      observedPurchaseCount++;
      final observation = event.observation;
      for (final item in observation.items) {
        final unitPrice = item.unitPrice;
        // A missing price teaches nothing about spend, and a negative one
        // is a data error; both are left out of every total.
        if (unitPrice == null || unitPrice < 0) continue;
        final currency = item.currency;
        if (currency == null || currency.isEmpty) continue;
        final amount = unitPrice * item.quantity;
        totalsByCurrency[currency] = (totalsByCurrency[currency] ?? 0) + amount;
        final store = observation.store;
        if (store == null || store.isEmpty) continue;
        totalsByStore.putIfAbsent(store, () => {})[currency] =
            (totalsByStore[store]![currency] ?? 0) + amount;
      }
    }

    return SpendProjection(
      since: since.toUtc(),
      until: untilAt,
      totalsByCurrency: totalsByCurrency,
      totalsByStore: totalsByStore,
      observedPurchaseCount: observedPurchaseCount,
    );
  }
}

_ProductUse _useOf(
  Map<ProductId, _ProductUse> perProduct,
  ProductSnapshot snapshot,
) => perProduct.putIfAbsent(snapshot.productId, () => _ProductUse(snapshot));

final class _ProductUse {
  _ProductUse(this.snapshot);

  final ProductSnapshot snapshot;
  int consumedUnits = 0;
  int discardedUnits = 0;
}
