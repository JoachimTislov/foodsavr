import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../controllers/pending_items_controller.dart';
import '../../models/product_model.dart';
import 'pending_item_tile.dart';

/// The withheld lines of one receipt with its store and date, a line
/// selection and the action that adds the kept lines and discards the rest.
class PendingReviewCard extends StatelessWidget {
  const PendingReviewCard({
    super.key,
    required this.review,
    required this.products,
    required this.onKeep,
    required this.onKeepAll,
    required this.onTargetPicked,
    required this.onQuantityChanged,
    required this.onSave,
  });

  final PendingReview review;

  /// The user's products, offered as targets for each kept line (#739).
  final List<Product> products;

  final void Function(PendingItem item, bool keep) onKeep;
  final ValueChanged<bool> onKeepAll;

  /// Receives the line and the picked product id, or null to create a new
  /// product (#739).
  final void Function(PendingItem item, String? productId) onTargetPicked;

  /// Receives the line and its edited count (#739).
  final void Function(PendingItem item, int quantity) onQuantityChanged;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final saving = review.status == PendingSaveStatus.saving;
    final kept = review.keptCount;
    final allKept = kept == review.items.length;
    final purchased = review.purchasedAt;
    final error = review.status == PendingSaveStatus.failed
        ? (review.failedItems > 0
              ? 'pendingItems.partlyFailed'.plural(
                  review.failedItems,
                  namedArgs: {'count': '${review.failedItems}'},
                )
              : 'pendingItems.saveFailed'.tr())
        : null;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Material3Config.spacing8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: Text(
                review.storeChain ?? 'receipt.unknownStore'.tr(),
                style: theme.textTheme.titleMedium,
              ),
              subtitle: Text(
                [
                  'pendingItems.count'.plural(
                    review.items.length,
                    namedArgs: {'count': '${review.items.length}'},
                  ),
                  if (purchased != null)
                    DateFormat.yMMMd(
                      context.locale.toString(),
                    ).format(purchased),
                ].join(' · '),
              ),
              trailing: TextButton(
                onPressed: saving ? null : () => onKeepAll(!allKept),
                child: Text(
                  allKept
                      ? 'pendingItems.deselectAll'.tr()
                      : 'pendingItems.selectAll'.tr(),
                ),
              ),
            ),
            for (final item in review.items)
              PendingItemTile(
                item: item,
                products: products,
                onChanged: saving ? null : (keep) => onKeep(item, keep),
                onTargetPicked: saving
                    ? null
                    : (productId) => onTargetPicked(item, productId),
                onQuantityChanged: saving
                    ? null
                    : (quantity) => onQuantityChanged(item, quantity),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Material3Config.spacing16,
                  Material3Config.spacing8,
                  Material3Config.spacing16,
                  0,
                ),
                child: Text(
                  error,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Material3Config.spacing16,
                Material3Config.spacing12,
                Material3Config.spacing16,
                Material3Config.spacing8,
              ),
              child: FilledButton.icon(
                onPressed: saving ? null : onSave,
                icon: saving
                    ? const SizedBox.square(
                        dimension: Material3Config.spacing16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(kept > 0 ? Icons.check : Icons.delete_outline),
                label: Text(switch ((kept, error != null)) {
                  (0, _) => 'pendingItems.discardAll'.tr(),
                  (_, true) => 'common.tryAgain'.tr(),
                  _ => 'pendingItems.add'.plural(
                    kept,
                    namedArgs: {'count': '$kept'},
                  ),
                }),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
