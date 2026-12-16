import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/catalogue/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/views/add_product_to_collection_view.dart';
import 'package:foodsavr/widgets/product/product_icon.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_translation_loader.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _MockCollectionService extends Mock implements CollectionService {}

void main() {
  late TestTranslationLoader translations;
  late FakeCatalogueApi catalogue;
  late FakeInventoryApi inventory;
  late _MockCollectionService collectionService;

  const userId = 'user-1';
  const owner = OwnerId(userId);
  const personalItem = CatalogueEntry(
    id: 'personal-oat',
    ownerId: owner,
    name: 'Oat Barista',
    notes: 'Favorite oat milk',
    category: 'dairy',
  );
  const essentialMilk = CatalogueEntry(
    id: 'global-milk',
    ownerId: OwnerId('global'),
    name: 'Whole Milk',
    notes: 'Fresh whole milk, 1 l',
    category: 'dairy',
    barcode: '7090000000011',
  );
  const essentialApples = CatalogueEntry(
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
    catalogue = FakeCatalogueApi(
      globalEntries: [essentialMilk, essentialApples],
    );
    await catalogue.savePersonal(personalItem);
    inventory = FakeInventoryApi();
    final auth = _MockAuthService();
    when(auth.getUserId).thenReturn(userId);
    collectionService = _MockCollectionService();
    when(
      () => collectionService.addProductsToCollection(any(), any()),
    ).thenAnswer((_) async {});

    getIt
      ..registerSingleton<CatalogueApi>(catalogue)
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

    final personal = await catalogue.listPersonal(owner);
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
}
