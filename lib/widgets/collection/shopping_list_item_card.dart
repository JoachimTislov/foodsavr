import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../models/stocked_product.dart';
import '../../utils/app_theme.dart';
import '../common/quick_actions.dart';

/// A shopping-list row that keeps the bought toggle visible at all times and
/// exposes [QuickActions] (also on the trailing menu button).
class ShoppingListItemCard extends StatelessWidget {
  final StockedProduct product;
  final bool bought;

  /// A change to this item is still being saved, so no other one can start.
  final bool busy;

  /// Hides the bought toggle when a SelectableItem wrapper paints its own
  /// checkbox, so select mode shows exactly one box per row.
  final bool showBoughtToggle;
  final ValueChanged<bool?> onBoughtChanged;
  final VoidCallback onIncrease;
  final VoidCallback onDecrease;
  final VoidCallback onTap;
  final Future<void> Function() onEdit;

  /// Null hides the action, as for a free-text item.
  final Future<void> Function()? onMove;
  final Future<void> Function()? onDuplicate;
  final Future<void> Function() onDelete;

  /// Enters selection mode from the menu.
  final VoidCallback? onSelect;

  const ShoppingListItemCard({
    super.key,
    required this.product,
    required this.bought,
    this.busy = false,
    this.showBoughtToggle = true,
    required this.onBoughtChanged,
    required this.onIncrease,
    required this.onDecrease,
    required this.onTap,
    required this.onEdit,
    this.onMove,
    this.onDuplicate,
    required this.onDelete,
    this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final actions = [
      QuickAction(
        label: 'product.edit'.tr(),
        icon: Icons.edit_outlined,
        onSelected: () => _run(context, onEdit),
      ),
      if (onMove case final move?)
        QuickAction(
          label: 'collection.move'.tr(),
          icon: Icons.drive_file_move_outlined,
          onSelected: () => _run(context, move),
        ),
      if (onDuplicate case final duplicate?)
        QuickAction(
          label: 'collection.duplicate'.tr(),
          icon: Icons.copy_outlined,
          onSelected: () => _run(context, duplicate),
        ),
      QuickAction(
        label: 'common.delete'.tr(),
        icon: Icons.delete_outline,
        onSelected: () => _run(context, onDelete),
      ),
      if (onSelect case final select?)
        QuickAction(
          label: 'selection.action'.tr(),
          icon: Icons.checklist,
          onSelected: select,
        ),
    ];
    return QuickActions(
      actions: busy ? const [] : actions,
      child: Card(
        elevation: 1,
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        color: bought
            ? colorScheme.surfaceContainerHighest
            : colorScheme.surface,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppSizes.listRow),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                if (showBoughtToggle)
                  Checkbox(
                    value: bought,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onChanged: busy ? null : onBoughtChanged,
                  ),
                Expanded(
                  child: InkWell(
                    onTap: onTap,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: kMinInteractiveDimension,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            product.name,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              decoration: bought
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (product.description.isNotEmpty)
                            Text(
                              product.description,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Decreasing to zero removes the item.
                    IconButton(
                      icon: Icon(
                        product.quantity <= 1
                            ? Icons.delete_outline
                            : Icons.remove,
                      ),
                      tooltip: product.quantity <= 1
                          ? 'collection.removeItem'.tr()
                          : 'a11y.decreaseQuantity'.tr(),
                      onPressed: busy ? null : onDecrease,
                      constraints: const BoxConstraints(
                        minWidth: kMinInteractiveDimension,
                        minHeight: kMinInteractiveDimension,
                      ),
                    ),
                    // A fixed minimum keeps the buttons still while counting.
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 24),
                      child: Text(
                        '${product.quantity}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add),
                      tooltip: 'a11y.increaseQuantity'.tr(),
                      onPressed: busy ? null : onIncrease,
                      constraints: const BoxConstraints(
                        minWidth: kMinInteractiveDimension,
                        minHeight: kMinInteractiveDimension,
                      ),
                    ),
                  ],
                ),
                PopupMenuButton<QuickAction>(
                  enabled: !busy,
                  onSelected: (action) => action.onSelected(),
                  itemBuilder: (context) => [
                    for (final action in actions)
                      PopupMenuItem(value: action, child: Text(action.label)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Runs a quick action from either menu and reports a failure that its
  /// handler did not.
  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    // Captured first: the action can remove this row.
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(content: Text('common.somethingWentWrong'.tr())),
      );
    }
  }
}
