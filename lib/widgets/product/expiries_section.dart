import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../models/registration_draft.dart';
import 'estimated_expiry_indicator.dart';

/// The dated stock batches of a registration draft, each removable.
class ExpiriesSection extends StatelessWidget {
  final List<DraftBatch> batches;
  final VoidCallback? onAdd;
  final VoidCallback? onScan;
  final ValueChanged<int> onRemove;

  const ExpiriesSection({
    super.key,
    required this.batches,
    this.onAdd,
    this.onScan,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                'product.expiries'.tr(),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Wrap(
                spacing: 8,
                children: [
                  if (onScan != null)
                    TextButton.icon(
                      icon: const Icon(Icons.document_scanner_outlined),
                      label: Text('product.scan_expiry'.tr()),
                      onPressed: onScan,
                    ),
                  if (onAdd != null)
                    TextButton.icon(
                      icon: const Icon(Icons.add),
                      label: Text('product.add_expiry'.tr()),
                      onPressed: onAdd,
                    ),
                ],
              ),
            ],
          ),
        ),
        ...batches.asMap().entries.map((entry) {
          final idx = entry.key;
          final batch = entry.value;
          final dateText = DateFormat.yMMMd().format(batch.expiryDate);
          return ListTile(
            title: batch.estimated
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(child: Text(dateText)),
                      const SizedBox(width: 6),
                      const EstimatedExpiryIndicator(),
                    ],
                  )
                : Text(dateText),
            subtitle: Text(
              'product.quantity_units'.tr(args: [batch.quantity.toString()]),
            ),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'a11y.removeExpiry'.tr(),
              onPressed: () => onRemove(idx),
            ),
          );
        }),
      ],
    );
  }
}
