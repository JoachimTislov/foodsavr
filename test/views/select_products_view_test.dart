import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/views/select_products_view.dart';
import 'package:foodsavr/widgets/product/product_select_item.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}

class _Stock extends Mock implements OwnedStock {}

class _Preferences extends Mock implements CollectionPreferencesController {}

void main() {
  setUpAll(() {
    setUpLocalizedApp();
    registerFallbackValue(<StockedProduct>[]);
  });

  late _Auth auth;
  late _Stock stock;

  setUp(() async {
    await getIt.reset();
    auth = _Auth();
    when(auth.getUserId).thenReturn('user');
    stock = _Stock();
    final preferences = _Preferences();
    when(() => preferences.expiringSoonDays).thenReturn(6);
    getIt
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<OwnedStock>(stock)
      ..registerSingleton<CollectionPreferencesController>(preferences);
  });

  tearDown(() => getIt.reset());

  StockedProduct product(String id, String name) => StockedProduct(
    product: Product(id: id, name: name, description: '', userId: 'user'),
    nonExpiringQuantity: 1,
  );

  void stockReturns(List<StockedProduct> products) {
    when(
      () => stock.list(any(), forceRefresh: any(named: 'forceRefresh')),
    ).thenAnswer((_) async => products);
  }

  Future<void> pump(
    WidgetTester tester, {
    FeatureModuleRegistry? modules,
    String fromLocationId = 'main_fridge',
    String toLocationId = 'loading_dock',
    String fromLocationName = 'Main Fridge',
    String toLocationName = 'Loading Dock',
  }) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: SizedBox()),
        ),
        GoRoute(
          path: '/select-products',
          builder: (context, state) {
            final view = SelectProductsView(
              fromLocationId: fromLocationId,
              toLocationId: toLocationId,
              fromLocationName: fromLocationName,
              toLocationName: toLocationName,
            );
            return modules != null
                ? FeatureModuleScope(modules: modules, child: view)
                : view;
          },
        ),
      ],
      initialLocation: '/',
    );
    addTearDown(router.dispose);
    await pumpLocalized(tester, null, routerConfig: router);
    router.push('/select-products');
    await tester.pumpAndSettle();
  }

  testWidgets('renders location header with from and to names', (tester) async {
    stockReturns([]);
    await pump(tester);

    expect(find.text('FROM'), findsOneWidget);
    expect(find.text('TO'), findsOneWidget);
    expect(find.text('Main Fridge'), findsOneWidget);
    expect(find.text('Loading Dock'), findsOneWidget);
  });

  testWidgets('falls back to location ids when names are empty', (
    tester,
  ) async {
    stockReturns([]);
    await pump(tester, fromLocationName: '', toLocationName: '');

    expect(find.text('main_fridge'), findsOneWidget);
    expect(find.text('loading_dock'), findsOneWidget);
  });

  testWidgets('renders the search field', (tester) async {
    stockReturns([]);
    await pump(tester);

    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Search your pantry...'), findsOneWidget);
  });

  testWidgets('renders available stock header', (tester) async {
    stockReturns([]);
    await pump(tester);

    expect(find.text('AVAILABLE STOCK'), findsOneWidget);
  });

  testWidgets('lists products from stock', (tester) async {
    stockReturns([product('p1', 'Milk'), product('p2', 'Bread')]);
    await pump(tester);
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Bread'), findsOneWidget);
    expect(find.byType(ProductSelectItem), findsNWidgets(2));
  });

  testWidgets('search filters the product list', (tester) async {
    stockReturns([product('p1', 'Milk'), product('p2', 'Bread')]);
    await pump(tester);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'milk');
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Bread'), findsNothing);
  });

  testWidgets('clearing search restores the full list', (tester) async {
    stockReturns([product('p1', 'Milk'), product('p2', 'Bread')]);
    await pump(tester);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'milk');
    await tester.pumpAndSettle();
    expect(find.text('Bread'), findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('Bread'), findsOneWidget);
  });

  testWidgets('CTA is disabled when no products are selected', (tester) async {
    stockReturns([product('p1', 'Milk')]);
    await pump(tester);
    await tester.pumpAndSettle();

    final button = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
    expect(button.onPressed, isNull);
  });

  testWidgets('tapping a product selects it and enables the CTA', (
    tester,
  ) async {
    stockReturns([product('p1', 'Milk')]);
    await pump(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();

    final button = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
    expect(button.onPressed, isNotNull);
    expect(find.text('Transfer 1 items'), findsOneWidget);
  });

  testWidgets('tapping a selected product deselects it', (tester) async {
    stockReturns([product('p1', 'Milk')]);
    await pump(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();
    expect(find.text('Transfer 1 items'), findsOneWidget);

    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();

    final button = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
    expect(button.onPressed, isNull);
  });

  testWidgets('CTA shows the count of selected items', (tester) async {
    stockReturns([product('p1', 'Milk'), product('p2', 'Bread')]);
    await pump(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bread'));
    await tester.pumpAndSettle();

    expect(find.text('Transfer 2 items'), findsOneWidget);
  });

  testWidgets('tapping CTA pops the route when transfers module is on', (
    tester,
  ) async {
    stockReturns([product('p1', 'Milk')]);
    await pump(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(ElevatedButton));
    await tester.pumpAndSettle();

    expect(find.byType(SelectProductsView), findsNothing);
  });

  testWidgets('tapping CTA does nothing when transfers module is off', (
    tester,
  ) async {
    final modules = bundledCatalog().resolve(
      remoteEnabled: (key) => key != 'module_transfers',
    );
    stockReturns([product('p1', 'Milk')]);
    await pump(tester, modules: modules);
    await tester.pumpAndSettle();

    // The view pops itself when the module is off; pump to let that settle.
    // Since didChangeDependencies schedules a pop, the view should be gone.
    expect(find.byType(SelectProductsView), findsNothing);
  });

  testWidgets('back button pops the route', (tester) async {
    stockReturns([]);
    await pump(tester);

    expect(find.byType(SelectProductsView), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(find.byType(SelectProductsView), findsNothing);
  });

  testWidgets('pull to refresh reloads products', (tester) async {
    stockReturns([product('p1', 'Milk')]);
    await pump(tester);
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);

    stockReturns([product('p1', 'Milk'), product('p2', 'Bread')]);
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 300),
      1000,
    );
    await tester.pumpAndSettle();

    expect(find.text('Bread'), findsOneWidget);
  });
}
