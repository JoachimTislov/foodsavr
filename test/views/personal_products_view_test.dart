import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/views/personal_products_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

void main() {
  late AddProductHarness harness;

  setUpAll(setUpLocalizedApp);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    harness = AddProductHarness();
    await harness.register();
    harness.catalog.personal['user'] = {
      'p-milk': const CatalogEntry(
        id: 'p-milk',
        ownerId: OwnerId('user'),
        name: 'Milk',
        barcode: '111',
        brand: 'TINE',
        category: 'dairy',
      ),
      'p-oats': const CatalogEntry(
        id: 'p-oats',
        ownerId: OwnerId('user'),
        name: 'Oats',
        category: 'pantry',
      ),
    };
    await harness.inventory.restoreEntry(
      InventoryEntry(
        id: InventoryEntryId('e-1'),
        ownerId: const OwnerId('user'),
        product: const ProductSnapshot(
          productId: ProductId('p-milk'),
          name: 'Milk',
          barcode: '111',
          category: 'dairy',
        ),
        quantity: 2,
        expiryDate: DateTime.now().add(const Duration(days: 3)),
      ),
    );
  });
  tearDown(() => getIt.reset());

  Future<void> pump(WidgetTester tester) async {
    harness.useTallWindow(tester);
    await pumpLocalized(tester, const PersonalProductsView());
    await tester.pumpAndSettle();
  }

  testWidgets(
    'lists owned base products incl. zero-stock with a read-only stock badge '
    'and no expiry-status filters',
    (tester) async {
      await pump(tester);

      expect(find.text('Products'), findsOneWidget);
      expect(find.text('Milk'), findsOneWidget);
      expect(find.text('Oats'), findsOneWidget);
      // Read-only stock summary: Oats has no stock instances.
      expect(find.text('2 in stock'), findsOneWidget);
      expect(find.text('Not in stock'), findsOneWidget);
      // No expiry-status filter chips on this surface (#1241 AC 2).
      expect(find.byType(FilterChip), findsNothing);
    },
  );

  testWidgets('search narrows the base-product list', (tester) async {
    await pump(tester);

    await tester.enterText(find.byType(TextField), 'oats');
    await tester.pumpAndSettle();

    expect(find.text('Oats'), findsOneWidget);
    expect(find.text('Milk'), findsNothing);
  });

  testWidgets(
    'deleting a row writes only the base product record, not inventory entries',
    (tester) async {
      await pump(tester);

      // Open the trailing menu of the Oats row (second tile) and delete it.
      await tester.tap(find.byIcon(Icons.more_vert).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete Product'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(
        harness.catalog.deleted,
        contains((const OwnerId('user'), 'p-oats')),
      );
      expect(find.text('Oats'), findsNothing);
      // The milk stock instance is instance lifecycle and stays untouched.
      final entries = await harness.inventory.listEntries(
        const OwnerId('user'),
      );
      expect(entries, hasLength(1));
      expect(entries.single.product.productId, const ProductId('p-milk'));
    },
  );
}
