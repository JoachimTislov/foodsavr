import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../controllers/pending_items_controller.dart';

/// One withheld receipt line: the printed text, what it resembles among the
/// user's products, and the count and shelf life it would be added with.
class PendingItemTile extends StatelessWidget {
  const PendingItemTile({
    super.key,
    required this.item,
    required this.onChanged,
  });

  final PendingItem item;

  /// Null while the review is saving.
  final ValueChanged<bool>? onChanged;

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
      subtitle: Text(
        [suggestion, details].join('\n'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      isThreeLine: true,
    );
  }
}
