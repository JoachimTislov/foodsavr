import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../domains/inventory/api.dart';
import 'estimated_expiry_indicator.dart';
import 'product_icon.dart';
import '../../utils/app_theme.dart';

/// One household stock batch on the personal product screen.
class StockBatchRow extends StatelessWidget {
  const StockBatchRow({
    super.key,
    required this.index,
    required this.entry,
    required this.location,
    this.onTap,
  });

  final int index;
  final InventoryEntry entry;
  final String location;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final expiry = entry.expiryDate;
    final title = expiry == null
        ? 'product.batchUndated'.tr(namedArgs: {'index': '$index'})
        : 'product.batchTitle'.tr(
            namedArgs: {
              'index': '$index',
              'date': DateFormat.MMMEd().format(expiry),
            },
          );
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        leading: ProductIcon(
          name: entry.product.name,
          category: entry.product.category,
          size: AppSizes.control,
        ),
        title: Text(title),
        subtitle: Text(
          [
            'product.batchMeta'.tr(namedArgs: {'count': '${entry.quantity}'}),
            location,
          ].join(' · '),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (entry.estimated) const EstimatedExpiryIndicator(),
            if (expiry != null) ...[
              const SizedBox(width: 4),
              Text(
                DateFormat.MMMd().format(expiry),
                style: theme.textTheme.labelLarge,
              ),
            ],
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}
