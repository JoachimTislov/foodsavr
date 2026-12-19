import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'dart:io';

import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/views/add_product_to_collection_view.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/widgets/product/product_icon.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/feature_modules.dart';
import '../helpers/test_translation_loader.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _MockCollectionService extends Mock implements CollectionService {}

void main() {
  late TestTranslationLoader translations;
  late FakeCatalogApi catalog;
  late FakeInventoryApi inventory;
  late _MockCollectionService collectionService;

  const userId = 'user-1';
  const owner = OwnerId(userId);
  const personalItem = CatalogEntry(
    id: 'personal-oat',
    ownerId: owner,
    name: 'Oat Barista',
    notes: 'Favorite oat milk',
    category: 'dairy',
  );
  const essentialMilk = CatalogEntry(
    id: 'global-milk',
    ownerId: OwnerId('global'),
    name: 'Whole Milk',
    notes: 'Fresh whole milk, 1 l',
    category: 'dairy',
    barcode: '7090000000011',
  );
  const essentialApples = CatalogEntry(
    id: 'global-apples',
    ownerId: OwnerId('global'),
    name: 'Apples',
    notes: 'Fresh apples, 1 kg',
    category: 'fruits',
    barcode: '7090000000103',
  );

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    translations = TestTranslationLoader();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
  });

  setUp(() async {
    await getIt.reset();
    catalog = FakeCatalogApi(globalEntries: [essentialMilk, essentialApples]);
    await catalog.savePersonal(personalItem);
    inventory = FakeInventoryApi();
    final auth = _MockAuthService();
    when(auth.getUserId).thenReturn(userId);
    collectionService = _MockCollectionService();
    when(
      () => collectionService.addProductsToCollection(any(), any()),
    ).thenAnswer((_) async {});

    getIt
      ..registerSingleton<CatalogApi>(catalog)
      ..registerSingleton<InventoryEntryApi>(inventory)
      ..registerSingleton<CollectionService>(collectionService)
      ..registerSingleton<IAuthService>(auth);
  });

  tearDown(() => getIt.reset());

  testWidgets('groups Your products and Essentials with search and 2-tap add', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        startLocale: const Locale('en'),
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: translations,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      AddProductToCollectionView.show(context, 'shop-1'),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Oat Barista'), findsOneWidget);
    expect(find.text('Whole Milk'), findsOneWidget);
    expect(find.text('Apples'), findsOneWidget);
    expect(find.byType(ProductIcon), findsNWidgets(3));

    // Search filters across both sections.
    await tester.enterText(find.byType(TextField), 'apple');
    await tester.pumpAndSettle();
    expect(find.text('Apples'), findsOneWidget);
    expect(find.text('Whole Milk'), findsNothing);

    // Tap essential + tap Add (2 taps).
    await tester.tap(find.text('Apples'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 1 item'));
    await tester.pumpAndSettle();

    final personal = await catalog.listPersonal(owner);
    final added = personal.singleWhere((e) => e.name == 'Apples');
    expect(added.barcode, '7090000000103');
    expect(added.globalProductId, 'global-apples');

    final entries = await inventory.listEntries(owner);
    expect(entries, hasLength(1));
    expect(entries.single.product.productId.value, added.id);
    expect(entries.single.locationId, 'shop-1');
    expect(entries.single.quantity, 1);

    verify(
      () => collectionService.addProductsToCollection('shop-1', [added.id]),
    ).called(1);
  });

  testWidgets('shopping lists off does not open the add picker', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final catalogYaml = File(featureModuleCatalogAsset).readAsStringSync();

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        startLocale: const Locale('en'),
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: translations,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: FeatureModuleScope(
              modules: FeatureModuleRegistry.parse(
                catalogYaml,
                remoteEnabled: (key) => key != 'module_shopping_lists',
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () =>
                        AddProductToCollectionView.show(context, 'shop-1'),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    var completed = false;
    final opened = AddProductToCollectionView.show(
      tester.element(find.text('open')),
      'shop-1',
    )..whenComplete(() => completed = true);
    await tester.pump();
    expect(completed, isTrue);
    expect(await opened, isNull);
    expect(find.text('Your products'), findsNothing);
    expect(find.text('Oat Barista'), findsNothing);
  });

  testWidgets('an open add picker closes when shopping lists turn off', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final resolver = liveResolver();

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        startLocale: const Locale('en'),
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: translations,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: FeatureModuleResolverScope(
              resolver: resolver,
              child: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () =>
                        AddProductToCollectionView.show(context, 'shop-1'),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Oat Barista'), findsOneWidget);

    await resolver.setHidden(FeatureModuleIds.shoppingLists, true);
    await tester.pumpAndSettle();

    expect(find.text('Oat Barista'), findsNothing);
    expect(find.text('Your products'), findsNothing);
  });
}
