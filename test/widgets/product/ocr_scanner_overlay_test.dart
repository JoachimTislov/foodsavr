import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/utils/app_theme.dart';
import 'package:foodsavr/widgets/product/ocr_scanner_overlay.dart';

void main() {
  group('OcrScannerOverlay', () {
    testWidgets('paints without blocking pointer events underneath', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => tapped = true,
                  child: const SizedBox.expand(),
                ),
                const OcrScannerOverlay(),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(OcrScannerOverlay), findsOneWidget);
      await tester.tap(find.byType(Stack).first);
      expect(tapped, isTrue);
    });

    test(
      'computeScanRect clamps on compact viewports and clears bottom bar',
      () {
        final phoneRect = OcrScannerOverlay.computeScanRect(
          const Size(390, 640),
        );
        expect(phoneRect.width, AppSizes.ocrScanHoleWidth);
        expect(phoneRect.height, AppSizes.ocrScanHoleHeight);
        // Bottom of viewfinder stays well above the bottom=96 hint text band.
        expect(phoneRect.bottom, lessThan(640 - 140));

        final compactRect = OcrScannerOverlay.computeScanRect(
          const Size(240, 200),
        );
        expect(compactRect.width, closeTo(240 * 0.88, 0.01));
        expect(compactRect.height, closeTo(200 * 0.28, 0.01));
      },
    );
  });
}
