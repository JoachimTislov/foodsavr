import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/widgets/receipt/grocery_import_notice.dart';

import '../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);
  for (final entry in {
    'en': ['product names', 'barcodes', 'quantity', 'purchase date'],
    'nb': ['produktnavn', 'strekkoder', 'antall', 'kjøpsdato'],
  }.entries) {
    testWidgets('import fields are disclosed in ${entry.key}', (tester) async {
      await pumpLocalized(
        tester,
        const Scaffold(body: GroceryImportNotice()),
        language: entry.key,
      );
      for (final field in entry.value) {
        expect(find.textContaining(field), findsOneWidget);
      }
    });
  }
}
