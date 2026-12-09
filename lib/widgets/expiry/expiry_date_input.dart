import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../utils/expiry_capture.dart';

/// A calendar picker with a separate camera action on OCR-capable devices.
class ExpiryDateInput extends StatefulWidget {
  final ExpiryCapture expiryCapture;
  final DateTime? date;
  final ValueChanged<DateTime> onChanged;

  const ExpiryDateInput({
    super.key,
    required this.expiryCapture,
    required this.date,
    required this.onChanged,
  });

  @override
  State<ExpiryDateInput> createState() => _ExpiryDateInputState();
}

class _ExpiryDateInputState extends State<ExpiryDateInput> {
  late final _canScan = widget.expiryCapture.canScanExpiry();

  Future<void> _capture({required bool scan}) async {
    final value = scan
        ? await widget.expiryCapture.scanExpiry(context)
        : await widget.expiryCapture.pickExpiry(context, widget.date);
    if (mounted && value != null) widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OutlinedButton.icon(
        onPressed: () => _capture(scan: false),
        icon: const Icon(Icons.event),
        label: Text(
          widget.date == null
              ? 'batchExpiry.setDate'.tr()
              : DateFormat.yMMMd(
                  context.locale.toString(),
                ).format(widget.date!),
        ),
      ),
      FutureBuilder<bool>(
        future: _canScan,
        builder: (context, snapshot) => snapshot.data == true
            ? OutlinedButton.icon(
                onPressed: () => _capture(scan: true),
                icon: const Icon(Icons.document_scanner_outlined),
                label: Text('product.scan_expiry'.tr()),
              )
            : const SizedBox.shrink(),
      ),
    ],
  );
}
