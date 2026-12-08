import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../controllers/pending_items_controller.dart';

/// One withheld receipt line: the printed text, what it resembles among the
/// user's products, the count and shelf life it would be added with, and,
/// with a suggestion, whether it is added to the suggested product.
class PendingItemTile extends StatelessWidget {
  const PendingItemTile({
    super.key,
    required this.item,
    required this.onChanged,
    required this.onUseSuggestion,
  });

  final PendingItem item;

  /// Null while the review is saving.
  final ValueChanged<bool>? onChanged;

  /// Null while the review is saving.
  final ValueChanged<bool>? onUseSuggestion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final evaluated = item.evaluated;
    final match = evaluated.match;
    final suggestion = item.hasSuggestion
        ? 'pendingItems.suggestion'.tr(
            namedArgs: {
              'name': match.product!.name,
              'percent': '${(match.confidence * 100).round()}',
            },
          )
        : 'pendingItems.noSuggestion'.tr();
    final details = [
      'pendingItems.quantity'.tr(
        namedArgs: {'count': '${evaluated.inventoryQuantity}'},
      ),
      if (evaluated.shelfLifeDays case final days?)
        'pendingItems.shelfLife'.plural(days, namedArgs: {'days': '$days'}),
    ].join(' · ');
    final name = evaluated.input.rawName.trim();
    return CheckboxListTile(
      value: item.keep,
      onChanged: onChanged == null ? null : (keep) => onChanged!(keep ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(name.isEmpty ? evaluated.input.barcode ?? '' : name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [suggestion, details].join('\n'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (item.hasSuggestion)
            Padding(
              padding: const EdgeInsets.only(top: Material3Config.spacing4),
              child: FilterChip(
                label: Text(
                  'pendingItems.useSuggestion'.tr(
                    namedArgs: {'name': match.product!.name},
                  ),
                ),
                selected: item.useSuggestion,
                onSelected: item.keep ? onUseSuggestion : null,
              ),
            ),
        ],
      ),
      isThreeLine: true,
    );
  }
}
