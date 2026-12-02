import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:logger/logger.dart';
import 'package:receipt_recognition/receipt_recognition.dart';

import '../../constants/adaptive_layout.dart';
import '../../constants/material3_config.dart';
import '../../services/receipt_ocr/receipt_photo_reader.dart';
import '../common/content_constraint.dart';

/// Scans a receipt from a photo: take or choose one, check the items that were
/// read, then add them.
class ReceiptPhotoScan extends StatefulWidget {
  final ReceiptPhotoReader reader;

  /// Where the items go, shown above the actions.
  final Widget? targetPicker;

  /// True while the items are being saved.
  final bool saving;

  /// Adds [receipt] without the [excluded] items.
  final void Function(
    RecognizedReceipt receipt,
    Set<RecognizedPosition> excluded,
  )
  onAdd;
  final VoidCallback onAddManually;
  final Logger logger;

  const ReceiptPhotoScan({
    super.key,
    required this.reader,
    required this.saving,
    required this.onAdd,
    required this.onAddManually,
    required this.logger,
    this.targetPicker,
  });

  @override
  State<ReceiptPhotoScan> createState() => _ReceiptPhotoScanState();
}

class _ReceiptPhotoScanState extends State<ReceiptPhotoScan> {
  bool _reading = false;
  double _progress = 0;
  String? _problem;
  RecognizedReceipt? _receipt;
  final Set<RecognizedPosition> _excluded = {};

  Future<void> _read(ReceiptPhotoSource source) async {
    // The reader opens the camera, so it is called before anything awaits.
    final reading = widget.reader.read(
      source,
      onProgress: (progress) {
        if (mounted) setState(() => _progress = progress);
      },
    );
    setState(() {
      _reading = true;
      _progress = 0;
      _problem = null;
    });
    try {
      final text = await reading;
      final receipt = text == null
          ? null
          : await ReceiptTextProcessor.processText(
              text,
              ReceiptOptions.defaults(),
            );
      if (!mounted || receipt == null) return;
      setState(() {
        _excluded.clear();
        if (receipt.positions.isEmpty) {
          _receipt = null;
          _problem = 'receipt.photo.noItems'.tr();
        } else {
          _receipt = receipt;
        }
      });
    } catch (e) {
      widget.logger.w('Could not read the receipt photo: $e');
      if (mounted) {
        setState(() => _problem = 'receipt.photo.failed'.tr());
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final receipt = _receipt;
    final kept = [
      if (receipt != null)
        for (final position in receipt.positions)
          if (!_excluded.contains(position)) position,
    ];
    final busy = _reading || widget.saving;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(Material3Config.spacing16),
      child: ContentConstraint(
        maxWidth: AdaptiveLayout.detailMaxWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.targetPicker case final picker?) ...[
              picker,
              const SizedBox(height: Material3Config.spacing16),
            ],
            if (_reading) ...[
              Text('receipt.photo.reading'.tr(), textAlign: TextAlign.center),
              const SizedBox(height: Material3Config.spacing12),
              LinearProgressIndicator(value: _progress > 0 ? _progress : null),
            ] else if (receipt == null) ...[
              Icon(
                Icons.receipt_long_outlined,
                size: 64,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: Material3Config.spacing12),
              Text(
                _problem ?? 'receipt.photo.hint'.tr(),
                textAlign: TextAlign.center,
              ),
            ] else ...[
              Text(
                'receipt.photo.check'.tr(),
                style: theme.textTheme.titleMedium,
              ),
              for (final position in kept)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(position.product.formattedValue),
                  subtitle: Text(position.price.formattedValue),
                  trailing: IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'receipt.photo.removeItem'.tr(),
                    onPressed: busy
                        ? null
                        : () => setState(() => _excluded.add(position)),
                  ),
                ),
              // A difference means a line was missed or misread.
              if (receipt.total case final total?)
                Text(
                  'receipt.photo.totals'.tr(
                    namedArgs: {
                      'items': receipt.calculatedTotal.formattedValue,
                      'total': total.formattedValue,
                    },
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color:
                        receipt.calculatedTotal.formattedValue ==
                            total.formattedValue
                        ? theme.colorScheme.onSurfaceVariant
                        : theme.colorScheme.error,
                  ),
                ),
              const SizedBox(height: Material3Config.spacing16),
              FilledButton.icon(
                onPressed: busy || kept.isEmpty
                    ? null
                    : () => widget.onAdd(receipt, Set.of(_excluded)),
                icon: widget.saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text('receipt.addItems'.tr()),
              ),
            ],
            const SizedBox(height: Material3Config.spacing16),
            if (receipt == null)
              FilledButton.icon(
                onPressed: busy ? null : () => _read(ReceiptPhotoSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text('receipt.photo.take'.tr()),
              )
            else
              OutlinedButton.icon(
                onPressed: busy ? null : () => _read(ReceiptPhotoSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text('receipt.photo.retake'.tr()),
              ),
            const SizedBox(height: Material3Config.spacing8),
            OutlinedButton.icon(
              onPressed: busy ? null : () => _read(ReceiptPhotoSource.gallery),
              icon: const Icon(Icons.image_outlined),
              label: Text('receipt.photo.choose'.tr()),
            ),
            const SizedBox(height: Material3Config.spacing8),
            TextButton(
              onPressed: busy ? null : widget.onAddManually,
              child: Text('receipt.addManually'.tr()),
            ),
          ],
        ),
      ),
    );
  }
}
