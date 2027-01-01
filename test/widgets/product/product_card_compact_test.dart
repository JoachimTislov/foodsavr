import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/widgets/product/product_card_compact.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/feature_modules.dart';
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

  StockedProduct product(
    String name, {
    String? category,
    DateTime? expiry,
    int quantity = 1,
    bool estimated = false,
  }) => StockedProduct(
    product: Product(
      id: 'p1',
      name: name,
      description: '',
      userId: 'user',
      category: category,
    ),
    expiries: expiry != null
        ? [
            ExpiryEntry(
              quantity: quantity,
              expirationDate: expiry,
              estimated: estimated,
            ),
          ]
        : [],
    nonExpiringQuantity: expiry == null ? quantity : 0,
  );

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    FeatureModuleRegistry? modules,
  }) async {
    await pumpLocalized(
      tester,
      modules != null
          ? FeatureModuleScope(
              modules: modules,
              child: Scaffold(body: child),
            )
          : Scaffold(body: child),
    );
  }

  testWidgets('renders name, category and quantity badge', (tester) async {
    await pump(
      tester,
      ProductCardCompact(
        product: product('Milk', category: 'dairy', quantity: 3),
      ),
    );

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Dairy'), findsOneWidget);
    expect(find.text('x3'), findsOneWidget);
  });

  testWidgets('renders without category', (tester) async {
    await pump(tester, ProductCardCompact(product: product('Mystery Item')));

    expect(find.text('Mystery Item'), findsOneWidget);
    expect(find.text('x1'), findsOneWidget);
  });

  testWidgets('calls onTap when tapped', (tester) async {
    var tapped = false;
    await pump(
      tester,
      ProductCardCompact(product: product('Milk'), onTap: () => tapped = true),
    );

    await tester.tap(find.byType(InkWell));
    expect(tapped, isTrue);
  });

  testWidgets('shows no expiration info when expiry tracking is off', (
    tester,
  ) async {
    final modules = bundledCatalog().resolve(
      remoteEnabled: (key) => key != 'module_expiry_tracking',
    );
    final soon = DateTime.now().add(const Duration(days: 3));
    await pump(
      tester,
      ProductCardCompact(product: product('Milk', expiry: soon)),
      modules: modules,
    );

    expect(find.textContaining('d remaining'), findsNothing);
  });

  testWidgets('shows expiration info when expiry tracking is on', (
    tester,
  ) async {
    final soon = DateTime.now().add(const Duration(days: 3));
    await pump(
      tester,
      ProductCardCompact(product: product('Milk', expiry: soon)),
    );

    expect(find.textContaining('d remaining'), findsOneWidget);
  });

  testWidgets('shows estimated indicator for estimated expiry', (tester) async {
    final soon = DateTime.now().add(const Duration(days: 3));
    await pump(
      tester,
      ProductCardCompact(
        product: product('Milk', expiry: soon, estimated: true),
      ),
    );

    expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
  });

  testWidgets('shows expired status for a past expiry', (tester) async {
    final past = DateTime.now().subtract(const Duration(days: 2));
    await pump(
      tester,
      ProductCardCompact(product: product('Milk', expiry: past)),
    );

    expect(find.text('Exp'), findsOneWidget);
  });

  testWidgets('uses 60px minimum row height even with minimal content', (
    tester,
  ) async {
    await pump(tester, ProductCardCompact(product: product('Milk')));

    expect(tester.getSize(find.byType(Card)).height, greaterThanOrEqualTo(60));
  });
}
