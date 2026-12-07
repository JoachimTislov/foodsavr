import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../models/product_model.dart';
import 'product_status_style.dart';

class ExpiriesSection extends StatelessWidget {
  final List<ExpiryEntry> expiries;
  final VoidCallback onAdd;
  final VoidCallback? onScan;
  final ValueChanged<int> onRemove;

  const ExpiriesSection({
    super.key,
    required this.expiries,
    required this.onAdd,
    this.onScan,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
                TextButton.icon(
                  icon: const Icon(Icons.add),
                  label: Text('product.add_expiry'.tr()),
                  onPressed: onAdd,
                ),
              ],
            ),
          ],
        ),
        ...expiries.asMap().entries.map((entry) {
          final idx = entry.key;
          final expiry = entry.value;
          return ListTile(
            title: Text(
              expiry.label(DateFormat.yMMMd().format(expiry.expirationDate)),
            ),
            subtitle: Text(
              'product.quantity_units'.tr(args: [expiry.quantity.toString()]),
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
