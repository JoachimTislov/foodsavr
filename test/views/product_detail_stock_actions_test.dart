import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/inventory_command.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/views/product_detail_view.dart';
import 'package:foodsavr/widgets/product/stock_actions.dart';
import 'package:mocktail/mocktail.dart';

import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

void main() {
  late AddProductHarness harness;
  final soon = DateTime(2030, 1, 1);
  final later = DateTime(2030, 2, 1);

  setUpAll(setUpLocalizedApp);

  setUp(() async {
    harness = AddProductHarness();
    await harness.register();
    when(
      () => getIt<CollectionService>().getInventoriesByProductId(any(), any()),
    ).thenAnswer((_) async => []);
  });

  tearDown(getIt.reset);

  Product seed({List<ExpiryEntry> expiries = const [], int undated = 0}) {
    final product = Product(
      id: 'milk',
      name: 'Milk',
      description: '',
      userId: 'user',
      expiries: expiries,
      nonExpiringQuantity: undated,
    );
    harness.repository.products.add(product);
    return product;
  }

  Product stored() => harness.repository.products.single;

  testWidgets('Used lowers the soonest expiry and Undo restores it', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    final product = seed(
      expiries: [
        ExpiryEntry(quantity: 1, expirationDate: later),
        ExpiryEntry(quantity: 2, expirationDate: soon),
      ],
    );
    await pumpLocalized(tester, ProductDetailView(product: product));

    await tester.tap(find.text('Used'));
    await tester.pumpAndSettle();
    expect(find.text('How many?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Used').last);
    await tester.pumpAndSettle();

    expect(stored().expiries, [
      ExpiryEntry(quantity: 1, expirationDate: later),
      ExpiryEntry(quantity: 1, expirationDate: soon),
    ]);
    final used = harness.repository.commands.single;
    expect(used.type, InventoryCommandType.consumed);
    expect(used.expirationDate, soon);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(stored().quantity, 3);
    final compensating = harness.repository.commands.last;
    expect(compensating.type, InventoryCommandType.dismissed);
    expect(compensating.dismissesEventId, used.id);
  });

  testWidgets('throwing away the last unit keeps the product at 0', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    final product = seed(undated: 1);
    await pumpLocalized(tester, ProductDetailView(product: product));

    await tester.tap(find.text('Thrown away'));
    await tester.pumpAndSettle();

    expect(stored().quantity, 0);
    expect(find.text('Out of stock'), findsOneWidget);
    expect(
      harness.repository.commands.single.type,
      InventoryCommandType.discarded,
    );
  });

  testWidgets('a card can be swiped or long-pressed', (tester) async {
    final product = seed(undated: 1);
    var changes = 0;
    await pumpLocalized(
      tester,
      Scaffold(
        body: StockActionGestures(
          product: product,
          onChanged: () => changes++,
          child: const SizedBox(height: 80, child: Text('card')),
        ),
      ),
    );

    await tester.longPress(find.text('card'));
    await tester.pumpAndSettle();
    expect(find.text('Thrown away'), findsOneWidget);
    await tester.tapAt(const Offset(1, 500));
    await tester.pumpAndSettle();

    await tester.drag(find.text('card'), const Offset(500, 0));
    await tester.pumpAndSettle();

    expect(
      harness.repository.commands.single.type,
      InventoryCommandType.consumed,
    );
    expect(changes, 1);
    expect(find.text('card'), findsOneWidget);
  });
}
