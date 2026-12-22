import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/features/loyalty_cards/utils/qr_encoder.dart';

/// High-contrast, scanner-ready QR Code widget.
///
/// Always renders snapped pure black modules on a pure white background with a
/// 4-module quiet zone on every side, even when the surrounding app theme is
/// dark.
class QrCodeWidget extends StatefulWidget {
  const QrCodeWidget({
    super.key,
    required this.data,
    this.size = 240,
    this.padding = const EdgeInsets.all(12),
  });

  final String data;
  final double size;
  final EdgeInsets padding;

  @override
  State<QrCodeWidget> createState() => _QrCodeWidgetState();
}

class _QrCodeWidgetState extends State<QrCodeWidget> {
  QrMatrix? _matrix;
  String? _encodeError;

  @override
  void initState() {
    super.initState();
    _encode();
  }

  @override
  void didUpdateWidget(covariant QrCodeWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      _encode();
    }
  }

  void _encode() {
    try {
      _matrix = QrEncoder.encode(widget.data);
      _encodeError = null;
    } on ArgumentError catch (error) {
      _matrix = null;
      _encodeError = error.message?.toString() ?? error.toString();
    }
  }

  @override
  Widget build(BuildContext context) {
    final matrix = _matrix;
    return Semantics(
      label: 'loyaltyCards.qrSemantics'.tr(),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Padding(
          padding: widget.padding,
          child: SizedBox.square(
            dimension: widget.size,
            child: matrix == null
                ? Center(
                    child: Text(
                      _encodeError ?? 'loyaltyCards.qrEncodeError'.tr(),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.black),
                    ),
                  )
                : CustomPaint(painter: QrCodePainter(matrix: matrix)),
          ),
        ),
      ),
    );
  }
}

/// Paints a [QrMatrix] onto a pure white canvas with pure black modules.
class QrCodePainter extends CustomPainter {
  QrCodePainter({required this.matrix});

  final QrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final side = math.min(size.width, size.height);
    if (side <= 0) return;

    final totalModules = matrix.totalSizeWithQuietZone;
    final rawModuleSize = side / totalModules;
    // Snap module size to whole logical pixels when >= 1.0 to avoid blurriness.
    final moduleSize = rawModuleSize >= 1.0
        ? math.max(1.0, rawModuleSize.floorToDouble())
        : rawModuleSize;
    final gridSide = moduleSize * totalModules;
    final originX = ((size.width - gridSide) / 2).floorToDouble();
    final originY = ((size.height - gridSide) / 2).floorToDouble();

    final darkPaint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;

    final quiet = matrix.quietZoneModules;
    final n = matrix.size;
    for (var row = 0; row < n; row++) {
      final top = originY + (quiet + row) * moduleSize;
      final bottom = originY + (quiet + row + 1) * moduleSize;
      var col = 0;
      while (col < n) {
        if (!matrix.moduleAt(row, col)) {
          col++;
          continue;
        }
        var endCol = col + 1;
        while (endCol < n && matrix.moduleAt(row, endCol)) {
          endCol++;
        }
        final left = originX + (quiet + col) * moduleSize;
        final right = originX + (quiet + endCol) * moduleSize;
        canvas.drawRect(Rect.fromLTRB(left, top, right, bottom), darkPaint);
        col = endCol;
      }
    }
  }

  @override
  bool shouldRepaint(covariant QrCodePainter oldDelegate) =>
      oldDelegate.matrix != matrix;
}
