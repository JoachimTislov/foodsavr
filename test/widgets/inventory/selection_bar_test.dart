import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/item_selection_controller.dart';
import 'package:foodsavr/models/action_edge.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/widgets/inventory/selection_bar.dart';

import '../../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);

  testWidgets('actions dock to the preferred action edge', (tester) async {
    const items = [
      StockedProduct(
        product: Product(
          id: 'milk',
          name: 'Milk',
          description: '',
          userId: 'u',
        ),
      ),
    ];
    final selection = ItemSelectionController()..select(['milk']);
    addTearDown(selection.dispose);

    Future<void> pump(ActionEdge edge) async {
      tester.view.physicalSize = const Size(480, 200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpLocalized(
        tester,
        Scaffold(
          body: SelectionBar(
            selection: selection,
            items: items,
            expiringSoonDays: 3,
            onMove: () {},
            onDelete: () {},
            actionEdge: edge,
          ),
        ),
      );
    }

    await pump(ActionEdge.trailing);
    final trailingCount = tester.getRect(find.text('1 selected'));
    final trailingSelectAll = tester.getRect(find.byTooltip('Select all'));
    final trailingDelete = tester.getRect(find.byTooltip('Delete'));
    expect(trailingSelectAll.left, greaterThan(trailingCount.right));
    expect(trailingDelete.left, greaterThan(trailingCount.right));

    await pump(ActionEdge.leading);
    final leadingCancel = tester.getRect(find.byTooltip('Cancel'));
    final leadingSelectAll = tester.getRect(find.byTooltip('Select all'));
    final leadingDelete = tester.getRect(find.byTooltip('Delete'));
    final leadingCount = tester.getRect(find.text('1 selected'));
    expect(leadingSelectAll.left, greaterThan(leadingCancel.right));
    expect(leadingCount.left, greaterThan(leadingDelete.right));
  });
}
