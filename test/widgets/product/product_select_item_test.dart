import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/widgets/product/product_select_item.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/localized_app.dart';

class _Preferences extends Mock implements CollectionPreferencesController {}

void main() {
  setUpAll(setUpLocalizedApp);

  setUp(() async {
    await getIt.reset();
    final preferences = _Preferences();
    when(() => preferences.expiringSoonDays).thenReturn(6);
    getIt.registerSingleton<CollectionPreferencesController>(preferences);
  });

  tearDown(() => getIt.reset());

  StockedProduct product(String name, {DateTime? expiry, int quantity = 1}) =>
      StockedProduct(
        product: Product(id: 'p1', name: name, description: '', userId: 'user'),
        expiries: expiry != null
            ? [ExpiryEntry(quantity: quantity, expirationDate: expiry)]
            : [],
        nonExpiringQuantity: expiry == null ? quantity : 0,
      );

  testWidgets('renders name, status and an unchecked checkbox', (tester) async {
    await pumpLocalized(
      tester,
      Scaffold(
        body: ProductSelectItem(
          product: product('Milk'),
          isSelected: false,
          onToggle: () {},
        ),
      ),
    );

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Status: '), findsOneWidget);
    expect(find.text('Fresh'), findsOneWidget);

    final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
    expect(checkbox.value, isFalse);
  });

  testWidgets('renders a checked checkbox when selected', (tester) async {
    await pumpLocalized(
      tester,
      Scaffold(
        body: ProductSelectItem(
          product: product('Milk'),
          isSelected: true,
          onToggle: () {},
        ),
      ),
    );

    final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
    expect(checkbox.value, isTrue);
  });

  testWidgets('tapping the row calls onToggle', (tester) async {
    var toggled = false;
    await pumpLocalized(
      tester,
      Scaffold(
        body: ProductSelectItem(
          product: product('Milk'),
          isSelected: false,
          onToggle: () => toggled = true,
        ),
      ),
    );

    await tester.tap(find.byType(InkWell));
    expect(toggled, isTrue);
  });

  testWidgets('tapping the checkbox calls onToggle', (tester) async {
    var toggled = false;
    await pumpLocalized(
      tester,
      Scaffold(
        body: ProductSelectItem(
          product: product('Milk'),
          isSelected: false,
          onToggle: () => toggled = true,
        ),
      ),
    );

    await tester.tap(find.byType(Checkbox));
    expect(toggled, isTrue);
  });

  testWidgets('shows expiring-soon status for a near expiry', (tester) async {
    final soon = DateTime.now().add(const Duration(days: 3));
    await pumpLocalized(
      tester,
      Scaffold(
        body: ProductSelectItem(
          product: product('Milk', expiry: soon),
          isSelected: false,
          onToggle: () {},
        ),
      ),
    );

    expect(find.text('Expires Soon'), findsOneWidget);
  });

  testWidgets('shows expired status for a past expiry', (tester) async {
    final past = DateTime.now().subtract(const Duration(days: 2));
    await pumpLocalized(
      tester,
      Scaffold(
        body: ProductSelectItem(
          product: product('Milk', expiry: past),
          isSelected: false,
          onToggle: () {},
        ),
      ),
    );

    expect(find.text('Expired'), findsOneWidget);
  });

  testWidgets('selected row shows a primary border', (tester) async {
    await pumpLocalized(
      tester,
      Scaffold(
        body: ProductSelectItem(
          product: product('Milk'),
          isSelected: true,
          onToggle: () {},
        ),
      ),
    );

    final container = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(InkWell),
            matching: find.byType(Container),
          )
          .first,
    );
    final decoration = container.decoration! as BoxDecoration;
    final border = decoration.border! as Border;
    expect(border.top.color, isNot(Colors.transparent));
  });

  testWidgets('unselected row shows a transparent border', (tester) async {
    await pumpLocalized(
      tester,
      Scaffold(
        body: ProductSelectItem(
          product: product('Milk'),
          isSelected: false,
          onToggle: () {},
        ),
      ),
    );

    final container = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(InkWell),
            matching: find.byType(Container),
          )
          .first,
    );
    final decoration = container.decoration! as BoxDecoration;
    final border = decoration.border! as Border;
    expect(border.top.color, Colors.transparent);
  });
}
