import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../controllers/multi_scan_controller.dart';
import 'estimated_expiry_indicator.dart';

class MultiScanPanel extends StatelessWidget {
  const MultiScanPanel({
    super.key,
    required this.controller,
    required this.onDone,
  });
  final MultiScanController controller;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Column(
      children: [
        Expanded(
          child: ListView(
            reverse: true,
            children: [
              for (final b in controller.batches.reversed)
                ListTile(
                  title: Text(
                    b.name ??
                        'batchExpiry.unknownScan'.tr(
                          namedArgs: {
                            'barcode': b.barcode,
                            'time': DateFormat.Hm().format(b.scannedAt),
                          },
                        ),
                  ),
                  subtitle: b.date == null
                      ? null
                      : b.estimated
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(DateFormat.yMMMd().format(b.date!)),
                            ),
                            const SizedBox(width: 6),
                            const EstimatedExpiryIndicator(),
                          ],
                        )
                      : Text(DateFormat.yMMMd().format(b.date!)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'batchExpiry.decrease'.tr(),
                        onPressed: controller.saving || b.saved
                            ? null
                            : () => controller.adjust(b, -1),
                        icon: const Icon(Icons.remove),
                      ),
                      Text('${b.quantity}'),
                      IconButton(
                        tooltip: 'batchExpiry.increase'.tr(),
                        onPressed: controller.saving || b.saved
                            ? null
                            : () => controller.adjust(b, 1),
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        FilledButton(
          onPressed: controller.saving || controller.batches.isEmpty
              ? null
              : onDone,
          child: Text('batchExpiry.done'.tr()),
        ),
      ],
    ),
  );
}
