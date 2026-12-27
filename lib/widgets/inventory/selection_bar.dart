import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../controllers/item_selection_controller.dart';
import '../../models/action_edge.dart';
import '../../models/stocked_product.dart';
import '../product/product_status_style.dart';
import '../../constants/stock_status.dart';

/// The header of selection mode: how many [items] are selected, ways to select
/// more, and what to do with them, docked to [actionEdge]. Back leaves the
/// mode.
class SelectionBar extends StatelessWidget {
  final ItemSelectionController selection;
  final List<StockedProduct> items;
  final int expiringSoonDays;

  /// Offers selection by expiry status.
  final bool byStatus;

  /// Null hides moving, for items that cannot be moved.
  final VoidCallback? onMove;
  final VoidCallback onDelete;

  /// Which edge the selection and item actions dock to.
  final ActionEdge actionEdge;

  const SelectionBar({
    super.key,
    required this.selection,
    required this.items,
    required this.expiringSoonDays,
    required this.onDelete,
    this.onMove,
    this.byStatus = true,
    this.actionEdge = ActionEdge.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final count = selection.among(items.map((item) => item.id)).length;
    final actions = [
      IconButton(
        icon: const Icon(Icons.select_all),
        tooltip: 'selection.all'.tr(),
        onPressed: () => selection.select(items.map((item) => item.id)),
      ),
      if (byStatus)
        PopupMenuButton<ProductStatus>(
          icon: const Icon(Icons.filter_alt_outlined),
          tooltip: 'selection.byStatus'.tr(),
          onSelected: (status) => selection.select([
            for (final item in items)
              if (item.statusWithin(expiringSoonDays) == status) item.id,
          ]),
          itemBuilder: (context) => [
            for (final status in ProductStatus.values)
              PopupMenuItem(value: status, child: Text(status.getMessage())),
          ],
        ),
      if (onMove != null)
        IconButton(
          icon: const Icon(Icons.drive_file_move_outlined),
          tooltip: 'selection.move'.tr(),
          onPressed: count > 0 ? onMove : null,
        ),
      IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: 'common.delete'.tr(),
        onPressed: count > 0 ? onDelete : null,
      ),
    ];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) => selection.clear(),
      child: Material(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: SafeArea(
          bottom: false,
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'common.cancel'.tr(),
                onPressed: selection.clear,
              ),
              if (actionEdge == ActionEdge.leading) ...actions,
              Expanded(
                child: Text(
                  'selection.count'.tr(namedArgs: {'count': '$count'}),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (actionEdge != ActionEdge.leading) ...actions,
            ],
          ),
        ),
      ),
    );
  }
}
