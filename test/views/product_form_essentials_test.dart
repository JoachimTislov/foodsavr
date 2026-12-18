import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_error_reporter.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/registration_draft.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/views/product_form_view.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_translation_loader.dart';
import '../support/app_flows.dart';
import '../support/recording_error_reporter.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _MockCollectionService extends Mock implements CollectionService {}

class _MockPreferencesController extends Mock
    implements CollectionPreferencesController {}

void main() {
  late TestTranslationLoader translations;
  late FakeCatalogApi catalog;
  late FakeInventoryApi inventory;
  late _MockCollectionService collectionService;
  late RecordingErrorReporter reporter;

  const userId = 'user-1';
  const owner = OwnerId(userId);
  const wholeMilk = CatalogEntry(
    id: 'global-milk-whole',
    ownerId: OwnerId('global'),
    name: 'Whole Milk',
    notes: 'Fresh whole milk, 1 l',
    category: 'dairy',
    barcode: '7090000000011',
  );
  const apples = CatalogEntry(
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
    catalog = FakeCatalogApi(globalEntries: const [wholeMilk, apples]);
    inventory = FakeInventoryApi();
    final auth = _MockAuthService();
    when(auth.getUserId).thenReturn(userId);
    collectionService = _MockCollectionService();
    when(() => collectionService.getCollection('inv')).thenAnswer(
      (_) async => const Collection(
        id: 'inv',
        name: 'Fridge',
        productIds: [],
        userId: userId,
      ),
    );

    final preferences = _MockPreferencesController();
    when(
      () => preferences.resolveDefaultInventoryId(),
    ).thenAnswer((_) async => null);
    when(() => preferences.expiringSoonDays).thenReturn(6);

    getIt
      ..registerSingleton<CatalogApi>(catalog)
      ..registerSingleton<InventoryApi>(inventory)
      ..registerSingleton<InventoryEntryApi>(inventory)
      ..registerSingleton<CollectionService>(collectionService)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<CollectionPreferencesController>(preferences);
    reporter = RecordingErrorReporter();
    getIt.registerSingleton<IErrorReporter>(reporter);
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  Future<void> openForm(
    WidgetTester tester, {
    CatalogEntry? product,
    RegistrationDraft? prefill,
    String? collectionId,
  }) async {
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
                  onPressed: () => ProductFormView.show(
                    context,
                    product: product,
                    prefill: prefill,
                    collectionId: collectionId,
                  ),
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
    tester.takeException();
  }

  CatalogEntry created() => catalog.personal[userId]!.values.single;

  testWidgets(
    'browsing essentials prefills name, category, description, barcode, and expiry',
    (tester) async {
      await openForm(tester, collectionId: 'inv');

      expect(find.text('Browse essentials'), findsOneWidget);
      await tester.tap(find.text('Browse essentials'));
      await tester.pumpAndSettle();

      expect(find.text('Whole Milk'), findsOneWidget);
      expect(find.text('Apples'), findsOneWidget);

      await tester.tap(find.text('Whole Milk'));
      await tester.pumpAndSettle();
      tester.takeException();

      await tester.tap(find.widgetWithText(FilledButton, 'Add Product'));
      await tester.pumpAndSettle();
      tester.takeException();

      final saved = created();
      expect(saved.name, 'Whole Milk');
      expect(saved.notes, 'Fresh whole milk, 1 l');
      expect(saved.category, 'dairy');
      expect(saved.barcode, '7090000000011');
      expect(saved.globalProductId, wholeMilk.id);
      final stock = await inventory.listEntries(owner);
      expect(stock, hasLength(1));
      expect(stock.single.locationId, 'inv');
      expect(stock.single.expiryDate, isNotNull);
    },
  );

  testWidgets('one-tap quick-add creates and adds essential immediately', (
    tester,
  ) async {
    await openForm(tester, collectionId: 'inv');

    await tester.tap(find.text('Browse essentials'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Whole Milk'),
        matching: find.byTooltip('Quick add'),
      ),
    );
    await tester.pumpAndSettle();

    final saved = created();
    expect(saved.name, 'Whole Milk');
    expect(saved.barcode, '7090000000011');
    expect(saved.globalProductId, wholeMilk.id);
    final stock = await inventory.listEntries(owner);
    expect(stock.single.locationId, 'inv');
    expect(find.text('Essentials'), findsNothing);
  });

  testWidgets('quick-adding an essential keeps scanned stock and barcode', (
    tester,
  ) async {
    await openForm(
      tester,
      collectionId: 'inv',
      prefill: const RegistrationDraft(
        barcode: '7038010000065',
        undatedQuantity: 2,
      ),
    );
    await tester.tap(find.text('Browse essentials'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Whole Milk'),
        matching: find.byTooltip('Quick add'),
      ),
    );
    await tester.pumpAndSettle();

    final saved = created();
    expect(saved.name, wholeMilk.name);
    expect(saved.barcode, '7038010000065');
    final stock = await inventory.listEntries(owner);
    expect(stock.single.expiryDate, isNull);
    expect(stock.single.quantity, 2);
    expect(stock.single.locationId, 'inv');
  });

  testWidgets('a failed quick-add shows an inline error and keeps browsing', (
    tester,
  ) async {
    when(
      () => collectionService.getCollection('inv'),
    ).thenThrow(Exception('offline'));
    await openForm(tester, collectionId: 'inv');

    await tester.tap(find.text('Browse essentials'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Whole Milk'),
        matching: find.byTooltip('Quick add'),
      ),
    );
    await tester.pumpAndSettle();

    final banner = find.byKey(const ValueKey('product-save-error'));
    expect(
      find.descendant(of: find.byType(Dialog), matching: banner),
      findsOneWidget,
    );
    expect(find.text('Could not save the product. Try again.'), findsOneWidget);
    expect(find.textContaining('offline'), findsNothing);
    expect(find.text('Whole Milk'), findsOneWidget);
    expect(catalog.personal, isEmpty);
    expect(reporter.recorded, hasLength(1));
    final semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(banner),
      isSemantics(
        label: 'Could not save the product. Try again.',
        isLiveRegion: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('hides Browse essentials when editing an existing product', (
    tester,
  ) async {
    const existing = CatalogEntry(id: 'p1', ownerId: owner, name: 'Milk');
    await openForm(tester, product: existing);

    expect(find.text('Browse essentials'), findsNothing);
  });
}
