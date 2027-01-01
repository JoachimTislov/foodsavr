import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/widgets/product/stock_actions.dart';
import 'package:foodsavr/app/route_intents.dart';
import 'package:mocktail/mocktail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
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
    expect(find.text('Expiring soon'), findsNothing);
    expect(find.textContaining('nothing expiring'), findsNothing);
    expect(find.textContaining('go shop'), findsNothing);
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

    expect(find.text('Expiring soon'), findsOneWidget);
    expect(find.byType(ExpiringItemCard), findsOneWidget);
    expect(find.text('Open Expiry'), findsOneWidget);
    expect(find.textContaining('View'), findsNothing);
    expect(find.text('Suggested for your shopping list'), findsNothing);
  });

  testWidgets('in-window items are soonest first and are not added to a list', (
    tester,
  ) async {
    final now = DateTime.now();
    StockedProduct item(String id, String name, int days) => StockedProduct(
      product: Product(id: id, name: name, description: '', userId: 'user'),
      expiries: [
        ExpiryEntry(
          quantity: 1,
          expirationDate: DateTime(now.year, now.month, now.day + days),
        ),
      ],
    );

    await pumpLocalized(
      tester,
      Scaffold(
        body: ExpiringSoonSection(
          onChanged: _noop,
          stockActions: _actions,
          routes: _Routes(),
          products: [item('bread', 'Bread', 5), item('milk', 'Milk', 1)],
        ),
      ),
    );

    final cards = find.byType(ExpiringItemCard);
    expect(cards, findsNWidgets(2));
    expect(
      find.descendant(of: cards.first, matching: find.text('Milk')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: cards.at(1), matching: find.text('Bread')),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(cards.first).dy,
      lessThan(tester.getTopLeft(cards.at(1)).dy),
    );
    expect(find.text('Suggested for your shopping list'), findsNothing);
    expect(find.text('New Shopping List'), findsNothing);
    expect(find.byIcon(Icons.shopping_basket_outlined), findsNothing);
    expect(find.text('Open Expiry'), findsOneWidget);
  });
}
