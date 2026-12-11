import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/widgets/product/stock_actions.dart';
import 'package:foodsavr/app/route_intents.dart';
import 'package:mocktail/mocktail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/widgets/dashboard/expiring_item_card.dart';
import 'package:foodsavr/widgets/dashboard/expiring_soon_section.dart';

import '../../support/localized_app.dart';

void _noop() {}

class _Service extends Mock implements ProductService {}

class _Errors extends Mock implements UserErrors {}

class _Routes extends Mock implements IntentRoutes {}

final _actions = StockActions(_Service(), _Errors());

void main() {
  setUpAll(setUpLocalizedApp);

  testWidgets('an empty section renders nothing', (tester) async {
    await pumpLocalized(
      tester,
      Scaffold(
        body: ExpiringSoonSection(
          products: [],
          onChanged: _noop,
          stockActions: _actions,
          routes: _Routes(),
        ),
      ),
    );

    expect(find.text('Expiring Soon'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(ExpiringItemCard), findsNothing);
  });

  testWidgets('a filled section lists its products without actions', (
    tester,
  ) async {
    final now = DateTime.now();
    await pumpLocalized(
      tester,
      Scaffold(
        body: ExpiringSoonSection(
          onChanged: _noop,
          stockActions: _actions,
          routes: _Routes(),
          products: [
            StockedProduct(
              product: Product(
                id: 'milk',
                name: 'Milk',
                description: '',
                userId: 'user',
              ),
              expiries: [
                ExpiryEntry(
                  quantity: 1,
                  expirationDate: DateTime(now.year, now.month, now.day + 2),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    expect(find.text('Expiring Soon'), findsOneWidget);
    expect(find.byType(ExpiringItemCard), findsOneWidget);
    expect(find.byType(TextButton), findsNothing);
    expect(find.textContaining('View'), findsNothing);
  });
}
