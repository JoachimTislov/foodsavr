import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../contracts/domain_event.dart';

/// History events that mention one personal product.
class ProductHistorySection extends StatelessWidget {
  const ProductHistorySection({super.key, required this.events});

  final List<DomainEvent> events;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'product.history'.tr(),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        if (events.isEmpty)
          Text(
            'product.historyEmpty'.tr(),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else
          for (final event in events)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(_icon(event)),
              title: Text(_title(event)),
              subtitle: Text(
                DateFormat.yMMMd().add_Hm().format(event.occurredAt.toLocal()),
              ),
            ),
      ],
    );
  }

  static IconData _icon(DomainEvent event) => switch (event) {
    StockConsumed() => Icons.restaurant,
    StockDiscarded() => Icons.delete_sweep_outlined,
    StockAdded() || ItemBought() => Icons.add_box_outlined,
    _ => Icons.history,
  };

  static String _title(DomainEvent event) => switch (event) {
    StockConsumed(:final lines) => 'consumption.usedMessage'.tr(
      namedArgs: {
        'name': lines.first.product.name,
        'quantity': '${lines.first.quantity.round()}',
      },
    ),
    StockDiscarded(:final lines) => 'consumption.thrownAwayMessage'.tr(
      namedArgs: {
        'name': lines.first.product.name,
        'quantity': '${lines.first.quantity.round()}',
      },
    ),
    StockAdded(:final lines) => lines.first.product.name,
    ItemBought(:final line) => line.product.name,
    _ => event.type,
  };
}
