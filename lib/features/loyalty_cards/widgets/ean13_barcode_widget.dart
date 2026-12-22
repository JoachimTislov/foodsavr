import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:foodsavr/features/loyalty_cards/utils/ean13_encoder.dart';

/// High-contrast, scanner-ready EAN-13 barcode widget.
///
/// Always renders pure black bars on a pure white background with ISO/IEC 15420
/// quiet zones (11 modules left, 7 modules right), even when the surrounding
/// app theme is dark.
class Ean13BarcodeWidget extends StatelessWidget {
  const Ean13BarcodeWidget({
    super.key,
    required this.digits,
    this.barHeight = 112,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
  });

  final String digits;
  final double barHeight;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final encoding = isValidEan13(digits) ? encodeEan13(digits) : null;

    return Semantics(
      label: digits,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Padding(
          padding: padding,
          child: encoding == null
              ? SizedBox(
                  height: barHeight,
                  child: Center(
                    child: Text(
                      digits,
                      style: const TextStyle(
                        color: Colors.black,
                        fontFamily: 'monospace',
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final maxWidth = constraints.maxWidth.isFinite
                        ? constraints.maxWidth
                        : 320.0;
                    return SizedBox(
                      width: maxWidth,
                      height: barHeight,
                      child: CustomPaint(
                        painter: Ean13BarcodePainter(encoding: encoding),
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// Paints an [Ean13Encoding] onto a pure white canvas with pure black bars.
class Ean13BarcodePainter extends CustomPainter {
  Ean13BarcodePainter({required this.encoding});

  final Ean13Encoding encoding;

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawRect(Offset.zero & size, bgPaint);

    if (size.width <= 0 || size.height <= 0) return;

    final totalModules = encoding.totalModules;
    final rawModuleWidth = size.width / totalModules;
    // Snap to integer logical pixels when space permits so scanner bars stay crisp.
    final moduleWidth = rawModuleWidth >= 1.0
        ? math.max(1.0, rawModuleWidth.floorToDouble())
        : rawModuleWidth;
    final contentWidth = moduleWidth * totalModules;
    final originX = ((size.width - contentWidth) / 2).floorToDouble();

    final digitFontSize = math.min(18.0, math.max(11.0, moduleWidth * 8.5));
    final digitRowHeight = digitFontSize * 1.35;
    final guardDrop = math.min(10.0, math.max(4.0, size.height * 0.08));
    final guardBottom = math.max(12.0, size.height - digitRowHeight);
    final dataBottom = math.max(8.0, guardBottom - guardDrop);

    final barPaint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;

    final leftQuiet = encoding.leftQuietModules;
    final modules = encoding.modules;
    final guardIndices = encoding.guardIndices;

    // Draw contiguous runs of bars (separating guard height from data height)
    // so adjacent dark bars never show subpixel seams.
    var i = 0;
    while (i < modules.length) {
      if (!modules[i]) {
        i++;
        continue;
      }
      final isGuard = guardIndices.contains(i);
      var end = i + 1;
      while (end < modules.length &&
          modules[end] &&
          guardIndices.contains(end) == isGuard) {
        end++;
      }
      final left = originX + (leftQuiet + i) * moduleWidth;
      final right = originX + (leftQuiet + end) * moduleWidth;
      final bottom = isGuard ? guardBottom : dataBottom;
      canvas.drawRect(Rect.fromLTRB(left, 0, right, bottom), barPaint);
      i = end;
    }

    final digitY = guardBottom + 2;
    final textStyle = TextStyle(
      color: Colors.black,
      fontFamily: 'monospace',
      fontSize: digitFontSize,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    void drawDigits(String text, double startX, double width) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: textStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final dx = startX + (width - painter.width) / 2;
      painter.paint(canvas, Offset(dx, digitY));
    }

    final d = encoding.digits;
    // First digit in the left quiet zone.
    drawDigits(d[0], originX, leftQuiet * moduleWidth);
    // Left 6 digits under modules 3..44 (42 modules).
    drawDigits(
      d.substring(1, 7),
      originX + (leftQuiet + 3) * moduleWidth,
      42 * moduleWidth,
    );
    // Right 6 digits under modules 50..91 (42 modules).
    drawDigits(
      d.substring(7, 13),
      originX + (leftQuiet + 50) * moduleWidth,
      42 * moduleWidth,
    );
  }

  @override
  bool shouldRepaint(covariant Ean13BarcodePainter oldDelegate) =>
      oldDelegate.encoding.digits != encoding.digits;
}
