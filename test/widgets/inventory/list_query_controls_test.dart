import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/constants/stock_status.dart';
import 'package:foodsavr/controllers/list_query_state.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/utils/app_theme.dart';
import 'package:foodsavr/widgets/inventory/list_query_controls.dart';
import 'package:foodsavr/widgets/inventory/list_sort_menu.dart';

import '../../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);

  for (final language in ['en', 'nb']) {
    for (final width in [390.0, 1280.0]) {
      testWidgets(
        'badges and sort sit above the search field at $width px in $language',
        (tester) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          // The test font (Ahem) is far wider than the real one.
          tester.platformDispatcher.textScaleFactorTestValue = 0.6;
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final state = ListQueryState('test');
          addTearDown(state.dispose);

          await pumpLocalized(
            tester,
            Theme(
              data: AppTheme.lightTheme,
              child: Scaffold(
                body: ListQueryControls(
                  state: state,
                  products: const [
                    StockedProduct(
                      product: Product(
                        id: 'milk',
                        name: 'Milk',
                        description: '',
                        userId: 'user',
                        category: 'dairy',
                      ),
                    ),
                  ],
                  collections: const [
                    Collection(
                      id: 'fridge',
                      name: 'Fridge',
                      productIds: [],
                      userId: 'user',
                    ),
                  ],
                ),
              ),
            ),
            language: language,
          );

          expect(tester.takeException(), isNull);
          final search = tester.getRect(find.byType(TextFormField));
          expect(search.height, greaterThanOrEqualTo(52));
          final sort = tester.getRect(find.byType(ListSortMenu));
          final badges = [
            ...find.byType(FilterChip).evaluate(),
            ...find.byType(Chip).evaluate(),
          ].map((e) => tester.getRect(find.byWidget(e.widget))).toList();
          // Every status, plus category and collection.
          expect(badges, hasLength(ProductStatus.values.length + 2));
          final controls = [...badges, sort];
          for (final control in controls) {
            expect(control.bottom, lessThanOrEqualTo(search.top));
            expect(control.left, greaterThanOrEqualTo(0));
            expect(control.right, lessThanOrEqualTo(width));
            expect(
              control.height,
              greaterThanOrEqualTo(kMinInteractiveDimension),
            );
          }
          for (var i = 0; i < controls.length; i++) {
            for (var j = i + 1; j < controls.length; j++) {
              expect(controls[i].overlaps(controls[j]), isFalse);
            }
          }
        },
      );
    }
  }

  testWidgets('showExpiryFilters=false hides expiry chips and sort option', (
    tester,
  ) async {
    final state = ListQueryState('test');
    addTearDown(state.dispose);

    await pumpLocalized(
      tester,
      Scaffold(
        body: ListQueryControls(
          state: state,
          products: const [],
          showExpiryFilters: false,
        ),
      ),
    );

    expect(find.byType(FilterChip), findsNothing);
    expect(find.byType(ListSortMenu), findsOneWidget);
    await tester.tap(find.byTooltip('Sort products'));
    await tester.pumpAndSettle();
    expect(find.text('Soonest expiry'), findsNothing);
    expect(find.text('Name'), findsOneWidget);
  });
}
