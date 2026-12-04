import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/views/expiry_review_view.dart';

import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);
  testWidgets('confirming an estimate replaces its date without adding stock', (
    tester,
  ) async {
    final harness = AddProductHarness();
    await harness.register();
    final product = Product(
      id: 'milk',
      name: 'Milk',
      description: '',
      userId: 'user',
      expiries: [
        ExpiryEntry(
          quantity: 2,
          estimated: true,
          expirationDate: DateTime.now(),
          registeredAt: DateTime.now(),
        ),
      ],
    );
    harness.repository.products.add(product);
    await pumpLocalized(
      tester,
      ExpiryReviewView(products: [product], service: getIt(), capture: getIt()),
    );
    expect(find.textContaining('Estimated:'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.event));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Estimated:'), findsNothing);
    expect(harness.repository.updated.single.expiries.single.quantity, 2);
    expect(
      harness.repository.updated.single.expiries.single.estimated,
      isFalse,
    );
  });
}
