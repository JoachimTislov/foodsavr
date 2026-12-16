import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../utils/app_theme.dart';

/// Decorative viewfinder overlay framing printed expiry dates in
/// `ExpiryScanView`.
class OcrScannerOverlay extends StatelessWidget {
  const OcrScannerOverlay({super.key});

  /// Centers the strip slightly above vertical midpoint so it clears the
  /// bottom hint text and manual-entry button inside `ExpiryScanView`.
  @visibleForTesting
  static RRect computeScanRect(Size size) {
    return RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(size.width / 2, size.height * 0.42),
        width: math.min(AppSizes.ocrScanHoleWidth, size.width * 0.88),
        height: math.min(AppSizes.ocrScanHoleHeight, size.height * 0.28),
      ),
      const Radius.circular(Material3Config.radiusLarge),
    );
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: CustomPaint(
          painter: _OcrScannerOverlayPainter(
            Theme.of(context).colorScheme.primary,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _OcrScannerOverlayPainter extends CustomPainter {
  _OcrScannerOverlayPainter(this.borderColor);

  final Color borderColor;

  static const _overlayColor = Color(0xAA000000);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final overlayPaint = Paint()..color = _overlayColor;
    final overlayPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final scanRect = OcrScannerOverlay.computeScanRect(size);
    final holePath = Path()..addRRect(scanRect);
    final combined = Path.combine(
      PathOperation.difference,
      overlayPath,
      holePath,
    );
    canvas.drawPath(combined, overlayPaint);

    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRRect(scanRect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _OcrScannerOverlayPainter oldDelegate) =>
      oldDelegate.borderColor != borderColor;
}
