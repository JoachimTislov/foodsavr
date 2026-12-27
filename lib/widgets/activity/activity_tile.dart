import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../domains/insights/api.dart';
import '../../models/activity_entry.dart';
import '../../models/inventory_command.dart';
import '../../utils/app_theme.dart';

/// One feed row: what happened, who did it and when, with its revert action.
class ActivityTile extends StatelessWidget {
  const ActivityTile({super.key, required this.entry, required this.onRevert});

  final ActivityEntry entry;

  /// Null while another entry is being reverted.
  final VoidCallback? onRevert;

  @override
  Widget build(BuildContext context) {
    final (icon, title) = switch (entry) {
      final ImportEntry import => (
        Icons.receipt_long_outlined,
        'activity.import'.tr(
          namedArgs: {
            'source': import.store ?? 'activity.receipt'.tr(),
            'count': '${import.itemCount}',
          },
        ),
      ),
      final CommandEntry command => (
        command.type == InventoryCommandType.consumed
            ? Icons.restaurant
            : Icons.delete_sweep_outlined,
        (command.type == InventoryCommandType.consumed
                ? 'consumption.usedMessage'
                : 'consumption.thrownAwayMessage')
            .tr(
              namedArgs: {
                'name': command.productName ?? '',
                'quantity': '${command.quantity}',
              },
            ),
      ),
    };
    final time = DateFormat.yMMMd(
      context.locale.toString(),
    ).add_Hm().format(entry.time);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppSizes.iconBoxLarge),
      child: ListTile(
        minTileHeight: AppSizes.iconBoxLarge,
        visualDensity: VisualDensity.standard,
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text('${'activity.actorYou'.tr()} · $time'),
        trailing: entry.reverted
            ? Text('activity.reverted'.tr())
            // Nothing to remove, or nothing left to put units back on.
            : switch (entry) {
                ImportEntry(:final productIds) => productIds.isEmpty,
                CommandEntry(:final productRemoved) => productRemoved,
              }
            ? null
            : TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(
                    kMinInteractiveDimension,
                    kMinInteractiveDimension,
                  ),
                ),
                onPressed: onRevert,
                child: Text('activity.revert'.tr()),
              ),
      ),
    );
  }
}

/// One feed row for a domain history event, with its domain revert action.
class DomainActivityTile extends StatelessWidget {
  const DomainActivityTile({
    super.key,
    required this.entry,
    required this.reverted,
    required this.onRevert,
  });

  final ActivityFeedEntry entry;

  /// Whether a revert already undid the entry's effect.
  final bool reverted;

  /// Null while another entry is being reverted, or when the inventory
  /// domain cannot revert this event.
  final VoidCallback? onRevert;

  @override
  Widget build(BuildContext context) {
    final (icon, title) = switch (entry.kind) {
      ActivityKind.added => (
        Icons.add_shopping_cart_outlined,
        'receipt.added'.tr(namedArgs: {'count': '${entry.quantity}'}),
      ),
      ActivityKind.consumed => (
        Icons.restaurant,
        'consumption.usedMessage'.tr(
          namedArgs: {
            'name': entry.summaryName ?? '',
            'quantity': '${entry.quantity}',
          },
        ),
      ),
      ActivityKind.discarded => (
        Icons.delete_sweep_outlined,
        'consumption.thrownAwayMessage'.tr(
          namedArgs: {
            'name': entry.summaryName ?? '',
            'quantity': '${entry.quantity}',
          },
        ),
      ),
      _ => (Icons.history, entry.summaryName ?? ''),
    };
    final time = DateFormat.yMMMd(
      context.locale.toString(),
    ).add_Hm().format(entry.occurredAt);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppSizes.iconBoxLarge),
      child: ListTile(
        minTileHeight: AppSizes.iconBoxLarge,
        visualDensity: VisualDensity.standard,
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text('${'activity.actorYou'.tr()} · $time'),
        trailing: reverted
            ? Text('activity.reverted'.tr())
            : onRevert == null
            ? null
            : TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(
                    kMinInteractiveDimension,
                    kMinInteractiveDimension,
                  ),
                ),
                onPressed: onRevert,
                child: Text('activity.revert'.tr()),
              ),
      ),
    );
  }
}
