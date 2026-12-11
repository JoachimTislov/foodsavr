import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/views/expiry_review_view.dart';
import 'package:intl/intl.dart';

import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);
  testWidgets('confirming an estimate replaces its date without adding stock', (
    tester,
  ) async {
    final harness = AddProductHarness();
    await harness.register();
    const catalogue = Product(
      id: 'milk',
      name: 'Milk',
      description: '',
      userId: 'user',
    );
    final registered = DateTime.now();
    await harness.inventory.addEntry(
      const OwnerId('user'),
      product: catalogue.snapshot,
      quantity: 2,
      operationId: const OperationId('estimate'),
      expiryDate: registered,
      estimated: true,
      registeredAt: registered,
    );
    final entry = (await harness.inventory.listEntries(
      const OwnerId('user'),
    )).single;
    final product = StockedProduct(
      product: catalogue,
      expiries: [
        ExpiryEntry(
          quantity: 2,
          estimated: true,
          expirationDate: entry.expiryDate!,
          registeredAt: registered,
          inventoryEntryId: entry.id.value,
        ),
      ],
    );
    harness.repository.products.add(catalogue);
    await pumpLocalized(
      tester,
      ExpiryReviewView(products: [product], service: getIt(), capture: getIt()),
    );
    // The estimated date renders without a redundant prefix (#803, rule 12).
    expect(find.textContaining('Estimated:'), findsNothing);
    expect(
      find.text(
        DateFormat.yMMMd().format(product.expiries.single.expirationDate),
      ),
      findsWidgets,
    );
    await tester.tap(find.byIcon(Icons.event));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Estimated:'), findsNothing);
    final confirmed = (await harness.inventory.listEntries(
      const OwnerId('user'),
    )).single;
    expect(confirmed.quantity, 2);
    expect(confirmed.estimated, isFalse);
  });
}
