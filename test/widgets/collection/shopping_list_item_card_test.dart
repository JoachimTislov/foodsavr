import 'package:flutter/gestures.dart' show kSecondaryButton;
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

  Future<void> pumpCard(
    WidgetTester tester,
    int quantity, {
    bool withMoveAndDuplicate = false,
    Future<void> Function()? onDelete,
  }) => pumpLocalized(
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
        onMove: withMoveAndDuplicate ? () async {} : null,
        onDuplicate: withMoveAndDuplicate ? () async {} : null,
        onDelete: onDelete ?? () async {},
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
    ]) {
      final size = tester.getSize(finder);
      expect(size.width, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));
    }
  });

  testWidgets('renders no trailing three-dot popup menu button', (
    tester,
  ) async {
    await pumpCard(tester, 2, withMoveAndDuplicate: true);

    expect(find.byType(PopupMenuButton), findsNothing);
    expect(find.byIcon(Icons.more_vert), findsNothing);
  });

  for (final gesture in ['long-press', 'right-click']) {
    testWidgets('a $gesture exposes every row action and runs it', (
      tester,
    ) async {
      var deleted = false;
      await pumpCard(
        tester,
        2,
        withMoveAndDuplicate: true,
        onDelete: () async => deleted = true,
      );

      if (gesture == 'long-press') {
        await tester.longPress(find.byType(ShoppingListItemCard));
      } else {
        await tester.tap(
          find.byType(ShoppingListItemCard),
          buttons: kSecondaryButton,
        );
      }
      await tester.pumpAndSettle();

      for (final label in ['Edit Product', 'Move', 'Duplicate', 'Delete']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.byType(PopupMenuItem<QuickAction>), findsNWidgets(4));

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(deleted, isTrue);
    });
  }

  testWidgets('exposes the row actions as screen-reader custom actions', (
    tester,
  ) async {
    await pumpCard(tester, 2, withMoveAndDuplicate: true);

    // QuickActions maps its actions one-to-one onto semantics custom actions.
    final quickActions = tester.widget<QuickActions>(find.byType(QuickActions));
    expect(
      quickActions.actions.map((action) => action.label),
      containsAll(['Edit Product', 'Move', 'Duplicate', 'Delete']),
    );
    expect(quickActions.actions, isNotEmpty);
  });
}
