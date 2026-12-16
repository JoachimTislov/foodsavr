import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/widgets/collection/shopping_list_item_card.dart';

import '../../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);

  StockedProduct item(int quantity) => StockedProduct(
    product: const Product(
      id: 'milk',
      name: 'Milk',
      description: '',
      userId: 'user',
    ),
    nonExpiringQuantity: quantity,
  );

  Future<void> pumpCard(WidgetTester tester, int quantity) => pumpLocalized(
    tester,
    Scaffold(
      body: ShoppingListItemCard(
        product: item(quantity),
        bought: false,
        onBoughtChanged: (_) {},
        onIncrease: () {},
        onDecrease: () {},
        onTap: () {},
        onEdit: () async {},
        onDelete: () async {},
      ),
    ),
  );

  testWidgets(
    'exposes localized tooltips on stepper buttons for quantity > 1',
    (tester) async {
      await pumpCard(tester, 2);

      expect(find.byTooltip('Decrease quantity'), findsOneWidget);
      expect(find.byTooltip('Increase quantity'), findsOneWidget);
      expect(find.byTooltip('Remove from list'), findsNothing);
    },
  );

  testWidgets('uses remove tooltip when quantity is 1', (tester) async {
    await pumpCard(tester, 1);

    expect(find.byTooltip('Remove from list'), findsOneWidget);
    expect(find.byTooltip('Increase quantity'), findsOneWidget);
    expect(find.byTooltip('Decrease quantity'), findsNothing);
  });
}
