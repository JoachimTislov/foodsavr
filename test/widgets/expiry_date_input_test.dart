import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/utils/product_add_helper.dart';
import 'package:foodsavr/widgets/expiry/add_expiry_sheet.dart';
import 'package:mocktail/mocktail.dart';

import '../support/localized_app.dart';

class _Capture extends Mock implements ProductAddHelper {
  _Capture(this.available);
  final bool available;

  @override
  Future<bool> canScanExpiry() async => available;

  @override
  Future<DateTime?> scanExpiry(BuildContext context) async =>
      DateTime(2027, 2, 3);
}

void main() {
  setUpAll(setUpLocalizedApp);
  for (final available in [true, false]) {
    testWidgets('expiry camera available = $available', (tester) async {
      await pumpLocalized(
        tester,
        Scaffold(body: AddExpirySheet(productAdd: _Capture(available))),
      );
      await tester.pumpAndSettle();
      final scan = find.text('Scan Expiry');
      expect(scan, available ? findsOneWidget : findsNothing);
      if (available) {
        await tester.tap(scan);
        await tester.pumpAndSettle();
        expect(find.text('Feb 3, 2027'), findsOneWidget);
      }
      expect(find.byIcon(Icons.event), findsOneWidget);
    });
  }
}
