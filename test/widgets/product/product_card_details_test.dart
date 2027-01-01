import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/widgets/product/product_card_details.dart';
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
    String description = '',
    String? category,
    DateTime? expiry,
    int quantity = 1,
    bool estimated = false,
    bool isGlobal = false,
  }) => StockedProduct(
    product: Product(
      id: 'p1',
      name: name,
      description: description,
      userId: 'user',
      category: category,
      isGlobal: isGlobal,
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

  testWidgets('renders name, description and quantity', (tester) async {
    await pump(
      tester,
      ProductCardDetails(
        product: product('Milk', description: 'Whole milk', quantity: 5),
      ),
    );

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Whole milk'), findsOneWidget);
    expect(find.text('Total Quantity'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
  });

  testWidgets('renders without description', (tester) async {
    await pump(tester, ProductCardDetails(product: product('Milk')));

    expect(find.text('Milk'), findsOneWidget);
  });

  testWidgets('shows edit and delete buttons when callbacks provided', (
    tester,
  ) async {
    await pump(
      tester,
      ProductCardDetails(
        product: product('Milk'),
        onEdit: () {},
        onDelete: () {},
      ),
    );

    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
  });

  testWidgets('hides edit and delete buttons when callbacks are null', (
    tester,
  ) async {
    await pump(tester, ProductCardDetails(product: product('Milk')));

    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });

  testWidgets('calls onTap when the card is tapped', (tester) async {
    var tapped = false;
    await pump(
      tester,
      ProductCardDetails(product: product('Milk'), onTap: () => tapped = true),
    );

    await tester.tap(find.byType(InkWell));
    expect(tapped, isTrue);
  });

  testWidgets('calls onEdit when the edit button is tapped', (tester) async {
    var edited = false;
    await pump(
      tester,
      ProductCardDetails(product: product('Milk'), onEdit: () => edited = true),
    );

    await tester.tap(find.byIcon(Icons.edit_outlined));
    expect(edited, isTrue);
  });

  testWidgets('calls onDelete when the delete button is tapped', (
    tester,
  ) async {
    var deleted = false;
    await pump(
      tester,
      ProductCardDetails(
        product: product('Milk'),
        onDelete: () => deleted = true,
      ),
    );

    await tester.tap(find.byIcon(Icons.delete_outline));
    expect(deleted, isTrue);
  });

  testWidgets('shows inventory names when provided', (tester) async {
    await pump(
      tester,
      ProductCardDetails(
        product: product('Milk'),
        inventoryNames: ['Fridge', 'Pantry'],
      ),
    );

    expect(find.text('Locations'), findsOneWidget);
    expect(find.text('Fridge, Pantry'), findsOneWidget);
  });

  testWidgets('hides locations row when inventoryNames is empty', (
    tester,
  ) async {
    await pump(
      tester,
      ProductCardDetails(product: product('Milk'), inventoryNames: const []),
    );

    expect(find.text('Locations'), findsNothing);
  });

  testWidgets('shows expirations list when product has expiries', (
    tester,
  ) async {
    final later = DateTime.now().add(const Duration(days: 30));
    await pump(
      tester,
      ProductCardDetails(product: product('Milk', expiry: later, quantity: 2)),
    );

    expect(find.text('Expirations'), findsOneWidget);
    expect(find.textContaining('units'), findsOneWidget);
  });

  testWidgets('shows global product badge for global products', (tester) async {
    await pump(
      tester,
      ProductCardDetails(product: product('Milk', isGlobal: true)),
    );

    expect(find.text('Type'), findsOneWidget);
    expect(find.text('Global Product'), findsOneWidget);
  });

  testWidgets(
    'shows status highlight when expiry tracking is on and product expires soon',
    (tester) async {
      final soon = DateTime.now().add(const Duration(days: 3));
      await pump(
        tester,
        ProductCardDetails(product: product('Milk', expiry: soon)),
      );

      // The friendly status and the detail line both show the days remaining.
      expect(find.textContaining('d remaining'), findsNWidgets(2));
    },
  );

  testWidgets('shows expired status for a past expiry', (tester) async {
    final past = DateTime.now().subtract(const Duration(days: 2));
    await pump(
      tester,
      ProductCardDetails(product: product('Milk', expiry: past)),
    );

    // "Expired" appears as the status title and again in the expirations list.
    expect(find.text('Expired'), findsNWidgets(2));
    expect(find.textContaining('days ago'), findsOneWidget);
  });

  testWidgets('shows no status highlight when expiry tracking is off', (
    tester,
  ) async {
    final modules = bundledCatalog().resolve(
      remoteEnabled: (key) => key != 'module_expiry_tracking',
    );
    final soon = DateTime.now().add(const Duration(days: 3));
    await pump(
      tester,
      ProductCardDetails(product: product('Milk', expiry: soon)),
      modules: modules,
    );

    expect(find.text('Expires Soon'), findsNothing);
  });

  testWidgets('shows estimated indicator for estimated expiry entries', (
    tester,
  ) async {
    final later = DateTime.now().add(const Duration(days: 30));
    await pump(
      tester,
      ProductCardDetails(
        product: product('Milk', expiry: later, estimated: true),
      ),
    );

    expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
  });

  testWidgets('keeps edit and delete buttons at 48px touch targets', (
    tester,
  ) async {
    await pump(
      tester,
      ProductCardDetails(
        product: product('Milk'),
        onEdit: () {},
        onDelete: () {},
      ),
    );

    for (final tooltip in ['Edit product', 'Delete product']) {
      final size = tester.getSize(find.byTooltip(tooltip));
      expect(size.width, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));
    }
  });
}
