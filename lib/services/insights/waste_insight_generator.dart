import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../../constants/product_categories.dart';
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

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  WasteInsightGenerator(this._events);

  @override
  Future<WasteInsight> generate(String userId) async {
    final now = clock();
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
