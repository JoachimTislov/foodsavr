import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/widgets/collection/shopping_list_item_card.dart';
import 'package:foodsavr/widgets/common/quick_actions.dart';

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

  testWidgets('uses 60px row rhythm and 48px targets without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await pumpCard(tester, 2);

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(Card)).height, greaterThanOrEqualTo(60));
    for (final finder in [
      find.byType(Checkbox),
      find.byTooltip('Decrease quantity'),
      find.byTooltip('Increase quantity'),
      find.byType(PopupMenuButton<QuickAction>),
    ]) {
      final size = tester.getSize(finder);
      expect(size.width, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));
    }
  });
}
