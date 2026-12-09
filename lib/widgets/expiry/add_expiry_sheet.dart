import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../utils/expiry_capture.dart';
import 'expiry_date_input.dart';

/// Bottom sheet that captures an expiry date and quantity in one step.
class AddExpirySheet extends StatefulWidget {
  final ExpiryCapture expiryCapture;

  const AddExpirySheet({super.key, required this.expiryCapture});

  /// Returns the chosen date and quantity, or null when dismissed.
  static Future<({DateTime date, int quantity})?> show(
    BuildContext context, {
    required ExpiryCapture expiryCapture,
  }) => showModalBottomSheet<({DateTime date, int quantity})>(
    context: context,
    isScrollControlled: true,
    builder: (_) => AddExpirySheet(expiryCapture: expiryCapture),
  );

  @override
  State<AddExpirySheet> createState() => _AddExpirySheetState();
}

class _AddExpirySheetState extends State<AddExpirySheet> {
  DateTime? _date;
  int _quantity = 1;

  @override
  Widget build(BuildContext context) {
    final date = _date;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          16,
          24,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'product.addExpiry'.tr(),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            ExpiryDateInput(
              expiryCapture: widget.expiryCapture,
              date: date,
              onChanged: (value) => setState(() => _date = value),
            ),
            Row(
              children: [
                Expanded(child: Text('batchExpiry.quantity'.tr())),
                IconButton(
                  icon: const Icon(Icons.remove),
                  tooltip: 'batchExpiry.decrease'.tr(),
                  onPressed: _quantity > 1
                      ? () => setState(() => _quantity--)
                      : null,
                ),
                Text('$_quantity'),
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: 'batchExpiry.increase'.tr(),
                  onPressed: () => setState(() => _quantity++),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: date == null
                  ? null
                  : () => Navigator.of(
                      context,
                    ).pop((date: date, quantity: _quantity)),
              child: Text('common.add'.tr()),
            ),
          ],
        ),
      ),
    );
  }
}
