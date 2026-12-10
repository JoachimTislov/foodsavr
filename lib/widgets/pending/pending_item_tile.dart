import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../controllers/pending_items_controller.dart';
import '../../models/product_model.dart';
import '../common/adaptive_sheet.dart';

/// One withheld receipt line: the printed text, what it resembles among the
/// user's products, the product its stock is added to, and the count and
/// shelf life it is added with.
class PendingItemTile extends StatelessWidget {
  const PendingItemTile({
    super.key,
    required this.item,
    required this.products,
    required this.onChanged,
    required this.onTargetPicked,
    required this.onQuantityChanged,
  });

  final PendingItem item;

  /// The user's products, offered as targets for this line (#739).
  final List<Product> products;

  /// Null while the review is saving.
  final ValueChanged<bool>? onChanged;

  /// Receives the picked product id, or null to create a new product under
  /// the printed line name (#739). Null while the review is saving.
  final ValueChanged<String?>? onTargetPicked;

  /// Receives the edited count. Null while the review is saving.
  final ValueChanged<int>? onQuantityChanged;

  /// Lets the user choose the product this line adds stock to: one of their
  /// own products, or a new product under the printed line name (#739).
  Future<void> _changeTarget(BuildContext context) async {
    final picked = await AdaptiveSheet.show<String>(
      context,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'pendingItems.pickProduct'.tr(),
            style: Theme.of(sheetContext).textTheme.titleLarge,
          ),
          const SizedBox(height: Material3Config.spacing8),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  leading: const Icon(Icons.add_circle_outline),
                  title: Text('pendingItems.createProduct'.tr()),
                  onTap: () => Navigator.pop(sheetContext, ''),
                ),
                if (products.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(Material3Config.spacing16),
                    child: Text('pendingItems.noProducts'.tr()),
                  ),
                for (final product in products)
                  ListTile(
                    leading: const Icon(Icons.inventory_2_outlined),
                    title: Text(product.name),
                    trailing: product.id == item.targetProductId
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => Navigator.pop(sheetContext, product.id),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked == null) return;
    onTargetPicked?.call(picked.isEmpty ? null : picked);
  }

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
      if (evaluated.shelfLifeDays case final days?)
        'pendingItems.shelfLife'.plural(days, namedArgs: {'days': '$days'}),
    ].join(' · ');
    final name = evaluated.input.rawName.trim();
    final targetId = item.targetProductId;
    final targetName = targetId == null
        ? null
        : products.where((product) => product.id == targetId).firstOrNull?.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          value: item.keep,
          onChanged: onChanged == null
              ? null
              : (keep) => onChanged!(keep ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(name.isEmpty ? evaluated.input.barcode ?? '' : name),
          subtitle: Text(
            details.isEmpty ? suggestion : [suggestion, details].join('\n'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          isThreeLine: true,
        ),
        if (item.keep)
          Padding(
            padding: const EdgeInsets.only(
              left: Material3Config.spacing16,
              right: Material3Config.spacing8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextButton.icon(
                  onPressed: onTargetPicked == null
                      ? null
                      : () => _changeTarget(context),
                  icon: Icon(
                    targetId == null
                        ? Icons.add_circle_outline
                        : Icons.inventory_2_outlined,
                  ),
                  label: Text(
                    targetId == null
                        ? 'pendingItems.newProduct'.tr()
                        : 'pendingItems.target'.tr(
                            namedArgs: {
                              'name':
                                  targetName ??
                                  (match.product?.id == targetId
                                      ? match.product?.name
                                      : null) ??
                                  targetId,
                            },
                          ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(child: Text('batchExpiry.quantity'.tr())),
                    IconButton(
                      icon: const Icon(Icons.remove),
                      tooltip: 'batchExpiry.decrease'.tr(),
                      onPressed: onQuantityChanged == null || item.quantity <= 1
                          ? null
                          : () => onQuantityChanged!(item.quantity - 1),
                    ),
                    Text('${item.quantity}'),
                    IconButton(
                      icon: const Icon(Icons.add),
                      tooltip: 'batchExpiry.increase'.tr(),
                      onPressed: onQuantityChanged == null
                          ? null
                          : () => onQuantityChanged!(item.quantity + 1),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}
