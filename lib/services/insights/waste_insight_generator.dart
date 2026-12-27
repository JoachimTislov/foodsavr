import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../../constants/product_categories.dart';
import '../../contracts/domain_event.dart';
import '../../contracts/ids.dart';
import '../../domains/insights/api.dart';
import '../../interfaces/i_inventory_event_repository.dart';
import '../../models/inventory_command.dart';
import '../../models/waste_insight.dart';
import 'insight_generator.dart';

@LazySingleton(as: InsightGenerator<WasteInsight>)
class WasteInsightGenerator implements InsightGenerator<WasteInsight> {
  static const int weekCount = 8;
  static const int topCategoryCount = 3;
  static const Duration _period = Duration(days: WasteInsight.periodDays);
  static const Duration _week = Duration(days: 7);

  final IInventoryEventRepository _events;

  /// The insights domain's read of `owners/{ownerId}/history`; null keeps
  /// the legacy inbox computation, and an empty domain history falls back
  /// to it too, so the migration never blanks the card.
  final InsightsApi? insightsApi;

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  WasteInsightGenerator(this._events, [this.insightsApi]);

  @override
  Future<WasteInsight> generate(String userId) async {
    final now = clock();
    final domain = await _fromDomain(userId, now);
    if (domain != null) return domain;
    return _fromInbox(userId, now);
  }

  /// The insight from the domain's history, or null when the domain read is
  /// unavailable or still empty. Nothing is logged on a failure: the owner's
  /// data never enters a log line, and the legacy path answers instead.
  Future<WasteInsight?> _fromDomain(String userId, DateTime now) async {
    final api = insightsApi;
    if (api == null) return null;
    final owner = OwnerId(userId);
    try {
      // No consumed/discarded domain event yet means usage history has not
      // been backfilled into the domain: the inbox still holds the truth.
      final newest = await api.getActivityFeed(
        owner,
        limit: 1,
        kinds: const {ActivityKind.consumed, ActivityKind.discarded},
      );
      if (newest.isEmpty) return null;

      // The weeks and the previous period come from one feed read over the
      // whole 60-day window, so every week boundary follows the same clock.
      final previousStart = now.subtract(_period * 2);
      final usage = await api.getActivityFeed(
        owner,
        since: previousStart,
        kinds: const {
          ActivityKind.consumed,
          ActivityKind.discarded,
          ActivityKind.reverted,
        },
      );
      // The current period and the top discarded products come from the
      // domain's own waste projection, which knows each product's category.
      final projection = await api.getWasteProjection(
        owner,
        since: now.subtract(_period),
      );

      final revertedShortfalls = <(StockEffectKind, OperationId), int>{};
      for (final entry in usage) {
        final source = entry.sourceEvent;
        if (source is StockEffectReverted) {
          final key = (source.effect, source.operationId);
          final existing = revertedShortfalls[key];
          if (existing == null || source.shortfall < existing) {
            revertedShortfalls[key] = source.shortfall;
          }
        }
      }

      int effectiveQuantityOf(ActivityFeedEntry entry) {
        final key = switch (entry.sourceEvent) {
          StockConsumed(:final operationId) => (
            StockEffectKind.consume,
            operationId,
          ),
          StockDiscarded(:final operationId) => (
            StockEffectKind.discard,
            operationId,
          ),
          _ => null,
        };
        if (key == null) return entry.quantity;
        final shortfall = revertedShortfalls[key];
        if (shortfall == null) return entry.quantity;
        if (entry.quantity <= 0) return 0;
        return shortfall.clamp(0, entry.quantity);
      }

      final currentStart = now.subtract(_period);
      UsageTotals totalsOf(bool Function(DateTime at) inPeriod) {
        var used = 0;
        var discarded = 0;
        for (final entry in usage) {
          if (!inPeriod(entry.occurredAt)) continue;
          if (entry.kind == ActivityKind.consumed) {
            used += effectiveQuantityOf(entry);
          } else if (entry.kind == ActivityKind.discarded) {
            discarded += effectiveQuantityOf(entry);
          }
        }
        return UsageTotals(used: used, discarded: discarded);
      }

      // The newest week stays open-ended, so an event stamped by a device
      // with a fast clock still counts.
      final weeks = [
        for (var age = weekCount - 1; age >= 0; age--)
          (
            start: now.subtract(_week * (age + 1)),
            totals: totalsOf(
              (at) =>
                  at.isAfter(now.subtract(_week * (age + 1))) &&
                  (age == 0 || !at.isAfter(now.subtract(_week * age))),
            ),
          ),
      ];

      return WasteInsight(
        current: UsageTotals(
          used: projection.consumedUnits,
          discarded: projection.discardedUnits,
        ),
        previous: totalsOf(
          (at) => at.isAfter(previousStart) && !at.isAfter(currentStart),
        ),
        topDiscarded: _topDiscardedOfDomain(projection.topDiscardedProducts),
        weeks: weeks,
      );
    } catch (_) {
      // The domain read is fail-soft: the inbox answers instead.
      return null;
    }
  }

  /// The top discarded categories of the domain's projection, largest first.
  List<CategoryWaste> _topDiscardedOfDomain(List<ProductWasteCount> products) {
    final quantities = <String?, int>{};
    for (final product in products) {
      final category = ProductCategory.normalize(product.product.category);
      quantities[category] =
          (quantities[category] ?? 0) + product.discardedUnits;
    }
    final sorted = quantities.entries.toList()
      ..sort((a, b) {
        final byQuantity = b.value.compareTo(a.value);
        return byQuantity != 0
            ? byQuantity
            : (a.key ?? '').compareTo(b.key ?? '');
      });
    return [
      for (final entry in sorted.take(topCategoryCount))
        (category: entry.key, quantity: entry.value),
    ];
  }

  /// The insight from the legacy event inbox.
  Future<WasteInsight> _fromInbox(String userId, DateTime now) async {
    final currentStart = now.subtract(_period);
    final previousStart = currentStart.subtract(_period);
    // The two periods also cover the weeks of the detail screen.
    final commands = await _events.listSince(userId, previousStart);

    // An undone action never happened.
    final dismissed = {
      for (final command in commands)
        if (command.type == InventoryCommandType.dismissed)
          command.dismissesEventId,
    };
    final actions = [
      for (final command in commands)
        if (command.type != InventoryCommandType.dismissed &&
            !dismissed.contains(command.id))
          command,
    ];

    // A period includes its end but not its start.
    UsageTotals totals(DateTime after, [DateTime? until]) => _totals([
      for (final action in actions)
        if (action.occurredAt.isAfter(after) &&
            (until == null || !action.occurredAt.isAfter(until)))
          action,
    ]);

    // The newest week and period stay open-ended, so an event stamped by a
    // device with a fast clock still counts.
    final weeks = [
      for (var age = weekCount - 1; age >= 0; age--)
        (
          start: now.subtract(_week * (age + 1)),
          totals: totals(
            now.subtract(_week * (age + 1)),
            age == 0 ? null : now.subtract(_week * age),
          ),
        ),
    ];

    return WasteInsight(
      current: totals(currentStart),
      previous: totals(previousStart, currentStart),
      topDiscarded: _topDiscarded([
        for (final action in actions)
          if (action.occurredAt.isAfter(currentStart)) action,
      ]),
      weeks: weeks,
    );
  }

  UsageTotals _totals(List<InventoryCommand> actions) {
    int sum(InventoryCommandType type) => actions
        .where((action) => action.type == type)
        .fold(0, (total, action) => total + action.quantity);
    return UsageTotals(
      used: sum(InventoryCommandType.consumed),
      discarded: sum(InventoryCommandType.discarded),
    );
  }

  List<CategoryWaste> _topDiscarded(List<InventoryCommand> actions) {
    final quantities = <String?, int>{};
    for (final action in actions) {
      if (action.type != InventoryCommandType.discarded) continue;
      final category = ProductCategory.normalize(action.category);
      quantities[category] = (quantities[category] ?? 0) + action.quantity;
    }
    final sorted = quantities.entries.toList()
      ..sort((a, b) {
        final byQuantity = b.value.compareTo(a.value);
        return byQuantity != 0
            ? byQuantity
            : (a.key ?? '').compareTo(b.key ?? '');
      });
    return [
      for (final entry in sorted.take(topCategoryCount))
        (category: entry.key, quantity: entry.value),
    ];
  }
}
