import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/inventory_command.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/user_error.dart';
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
    await tester.tap(find.byTooltip('Increase quantity'));
    await tester.tap(find.byTooltip('Increase quantity'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Used').last);
    await tester.pumpAndSettle();

    // Both soonest units, then one of the later entry.
    expect(stored().quantity, 0);
    final used = harness.repository.commands.toList();
    expect(used.map((c) => (c.type, c.expirationDate, c.quantity)), [
      (InventoryCommandType.consumed, soon, 2),
      (InventoryCommandType.consumed, later, 1),
    ]);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(stored().nonExpiringQuantity, 0);
    expect(
      stored().expiries,
      unorderedEquals([
        ExpiryEntry(quantity: 1, expirationDate: later),
        ExpiryEntry(quantity: 2, expirationDate: soon),
      ]),
    );
    final compensating = harness.repository.commands.skip(2).toList();
    expect(compensating.map((c) => c.type).toSet(), {
      InventoryCommandType.dismissed,
    });
    expect(compensating.map((c) => c.dismissesEventId), used.map((c) => c.id));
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
      tester
          .widget<ButtonStyleButton>(
            find.ancestor(
              of: find.text('Thrown away').first,
              matching: find.bySubtype<ButtonStyleButton>(),
            ),
          )
          .enabled,
      isFalse,
    );
    expect(
      harness.repository.commands.single.type,
      InventoryCommandType.discarded,
    );
  });

  test('concurrent actions do not lose a stock update', () async {
    final product = seed(undated: 2);
    final service = getIt<ProductService>();

    await Future.wait([
      service.takeStock(product.id, type: InventoryCommandType.consumed),
      service.takeStock(product.id, type: InventoryCommandType.consumed),
    ]);

    expect(stored().quantity, 0);
  });

  testWidgets('a card can be swiped or long-pressed', (tester) async {
    final product = seed(undated: 3);
    var changes = 0;
    await pumpLocalized(
      tester,
      Scaffold(
        body: StockActionGestures(
          actions: StockActions(getIt<ProductService>(), getIt<UserErrors>()),
          product: product,
          onChanged: () => changes++,
          child: const SizedBox(height: 80, child: Text('card')),
        ),
      ),
    );

    await tester.longPress(find.text('card'));
    await tester.pumpAndSettle();
    expect(find.text('Thrown away'), findsOneWidget);
    // More than one unit: each route asks how many.
    Future<void> confirm() async {
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Thrown away'));
    await confirm();
    await tester.drag(find.text('card'), const Offset(500, 0));
    await confirm();
    await tester.drag(find.text('card'), const Offset(-500, 0));
    await confirm();

    expect(harness.repository.commands.map((c) => c.type), [
      InventoryCommandType.discarded,
      InventoryCommandType.consumed,
      InventoryCommandType.discarded,
    ]);
    expect(changes, 3);
    expect(find.text('card'), findsOneWidget);
  });
}
