import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_error_reporter.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/registration_draft.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_lookup_queue.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/scan_stock_service.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:foodsavr/views/product_form_view.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/widgets/product/expiries_section.dart';
import 'package:foodsavr/widgets/product/quantity_section.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/feature_modules.dart';
import '../helpers/test_translation_loader.dart';
import '../support/fake_product_repository.dart';
import '../support/recording_error_reporter.dart';
import '../support/app_flows.dart';

final _translationLoader = MultiLocaleTestTranslationLoader();

class _MockAuthService extends Mock implements IAuthService {}

class _MockCollectionService extends Mock implements CollectionService {}

class _MockPreferencesController extends Mock
    implements CollectionPreferencesController {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];

  const userId = 'user-1';
  const owner = OwnerId(userId);
  late FakeCatalogApi catalog;
  late FakeInventoryApi inventory;
  late _MockCollectionService collectionService;
  late RecordingErrorReporter reporter;

  setUp(() async {
    await getIt.reset();
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await EasyLocalization.ensureInitialized();

    catalog = FakeCatalogApi();
    inventory = FakeInventoryApi();
    final repository = FakeProductRepository();
    getIt.registerSingleton<ProductService>(
      ProductService(
        repository,
        ProductModelValidator(),
        Logger(level: Level.off),
      ),
    );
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

    getIt.registerSingleton<CollectionService>(collectionService);
    getIt.registerSingleton<IAuthService>(auth);
    // No default inventory: stock without a collection stays unassigned.
    final preferences = _MockPreferencesController();
    when(
      () => preferences.resolveDefaultInventoryId(),
    ).thenAnswer((_) async => null);
    when(() => preferences.expiringSoonDays).thenReturn(6);
    getIt.registerSingleton<CollectionPreferencesController>(preferences);
    getIt.registerSingleton<CatalogApi>(catalog);
    getIt.registerSingleton<InventoryApi>(inventory);
    getIt.registerSingleton<InventoryEntryApi>(inventory);
    getIt.registerSingleton<ScanStockService>(
      ScanStockService(
        catalog,
        inventory,
        inventory,
        BarcodeLookupQueue.memory(),
      ),
    );
    reporter = RecordingErrorReporter();
    getIt.registerSingleton<IErrorReporter>(reporter);
    registerAppFlows();
  });

  // The test font is wider than the real one and overflows the expiry row;
  // layout overflow is not what these tests cover.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    tester.takeException();
  }

  Future<void> openForm(
    WidgetTester tester, {
    CatalogEntry? product,
    RegistrationDraft? prefill,
    String? collectionId,
    FeatureModuleRegistry? modules,
  }) async {
    final home = Scaffold(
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
    );
    // Tall enough for the lazy form list to build the expiry section.
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // Translations load through real asynchronous I/O.
    await tester.runAsync(() async {
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en')],
          path: 'assets/translations',
          assetLoader: _translationLoader,
          fallbackLocale: const Locale('en'),
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              home: modules == null
                  ? home
                  : FeatureModuleScope(modules: modules, child: home),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    });
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  final addButton = find.widgetWithText(FilledButton, 'Add Product');

  final scanned = const RegistrationDraft(
    barcode: '0000000999001',
    undatedQuantity: 1,
  );

  /// Reports [cameras] as the device's cameras.
  void mockCameras(WidgetTester tester, List<Object> cameras) {
    const channel = MethodChannel('plugins.flutter.io/camera');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => cameras,
    );
    BarcodeScannerService.refreshCameraDetection();
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      BarcodeScannerService.refreshCameraDetection();
    });
  }

  const backCamera = {
    'name': 'back',
    'lensFacing': 'back',
    'sensorOrientation': 90,
  };

  Map<String, CatalogEntry> personal() =>
      catalog.personal.putIfAbsent(userId, () => <String, CatalogEntry>{});

  Future<List<InventoryEntry>> entriesOfOwner() => inventory.listEntries(owner);

  testWidgets('A: an unknown barcode registers and places its stock', (
    tester,
  ) async {
    await openForm(tester, prefill: scanned, collectionId: 'inv');

    await tester.enterText(find.byType(TextFormField).first, 'Oat drink');
    await tester.tap(addButton);
    await settle(tester);

    expect(personal(), hasLength(1));
    final registered = personal().values.single;
    expect(registered.name, 'Oat drink');
    expect(registered.barcode, '0000000999001');
    final entries = await entriesOfOwner();
    final undated = entries.where((e) => e.expiryDate == null).single;
    expect(undated.quantity, 1);
    expect(undated.locationId, 'inv');
    expect(addButton, findsNothing);
  });

  testWidgets('repeated taps before a slow save completes register once', (
    tester,
  ) async {
    final assignment = Completer<Collection?>();
    when(
      () => collectionService.getCollection('inv'),
    ).thenAnswer((_) => assignment.future);
    await openForm(tester, prefill: scanned, collectionId: 'inv');
    await tester.enterText(find.byType(TextFormField).first, 'Oat drink');

    // Taps that land before the busy state rebuilds the button.
    final save = tester.widget<FilledButton>(addButton).onPressed!;
    save();
    save();
    save();
    await tester.pump();
    assignment.complete();
    await settle(tester);

    expect(personal(), hasLength(1));
    final entries = await entriesOfOwner();
    expect(entries.where((e) => e.expiryDate == null), hasLength(1));
  });

  testWidgets('a retry after a failed placement registers no second time', (
    tester,
  ) async {
    var attempts = 0;
    when(() => collectionService.getCollection('inv')).thenAnswer((_) async {
      if (attempts++ == 0) throw Exception('offline');
      return const Collection(
        id: 'inv',
        name: 'Fridge',
        productIds: [],
        userId: userId,
      );
    });
    await openForm(tester, prefill: scanned, collectionId: 'inv');
    await tester.enterText(find.byType(TextFormField).first, 'Oat drink');

    await tester.tap(addButton);
    await settle(tester);
    // Nothing was written while the placement failed, so the retry
    // registers exactly once.
    expect(personal(), isEmpty);
    await tester.tap(addButton);
    await settle(tester);

    expect(personal(), hasLength(1));
    expect(attempts, 2);
    expect(addButton, findsNothing);
  });

  testWidgets('B: editing keeps barcode, image and tags; rescan increments', (
    tester,
  ) async {
    final known = const CatalogEntry(
      id: 'p1',
      ownerId: owner,
      name: 'Milk',
      barcode: '0000001234567',
      imageUrl: 'https://img/milk.png',
      tags: ['en:organic'],
    );
    personal()['p1'] = known;
    await inventory.addEntry(
      owner,
      product: known.toSnapshot(),
      quantity: 1,
      operationId: const OperationId('seed-p1'),
    );
    await openForm(tester, product: known);

    await tester.enterText(find.byType(TextFormField).first, 'Oat milk');
    await tester.tap(find.text('Save'));
    await settle(tester);

    final saved = personal()['p1']!;
    expect(saved.name, 'Oat milk');
    expect(saved.barcode, known.barcode);
    expect(saved.imageUrl, known.imageUrl);
    expect(saved.tags, known.tags);
    expect(personal(), hasLength(1));

    final rescan = await getIt<ScanStockService>().addByBarcode(
      ownerId: owner,
      barcode: '1234567',
    );
    expect(rescan, isA<ScanStockAdded>());
    expect((rescan as ScanStockAdded).matchedExisting, isTrue);
    expect(rescan.entry.id, 'p1');
    expect(personal(), hasLength(1));
  });

  for (final tracking in [true, false]) {
    testWidgets('expiry scanning is offered = $tracking', (tester) async {
      mockCameras(tester, const [backCamera]);
      final catalog = File(featureModuleCatalogAsset).readAsStringSync();
      await openForm(
        tester,
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => tracking || key != 'module_expiry_tracking',
        ),
      );

      expect(
        find.text('Scan Expiry'),
        tracking ? findsOneWidget : findsNothing,
      );
      expect(find.text('Date stock'), tracking ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('inventory off does not open the add form', (tester) async {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en')],
          path: 'assets/translations',
          assetLoader: _translationLoader,
          fallbackLocale: const Locale('en'),
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              home: FeatureModuleScope(
                modules: FeatureModuleRegistry.parse(
                  catalog,
                  remoteEnabled: (key) => key != 'module_inventory',
                ),
                child: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () =>
                          ProductFormView.show(context, collectionId: 'inv'),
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
    });
    var completed = false;
    final opened = ProductFormView.show(
      tester.element(find.text('open')),
      collectionId: 'inv',
    )..whenComplete(() => completed = true);
    await tester.pump();
    expect(completed, isTrue);
    expect(await opened, isNull);
    expect(addButton, findsNothing);
    expect(find.text('Add Product'), findsNothing);
  });

  testWidgets('an open add form closes when inventory turns off', (
    tester,
  ) async {
    final resolver = liveResolver();
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en')],
          path: 'assets/translations',
          assetLoader: _translationLoader,
          fallbackLocale: const Locale('en'),
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              home: FeatureModuleResolverScope(
                resolver: resolver,
                child: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () =>
                          ProductFormView.show(context, collectionId: 'inv'),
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
    });
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(addButton, findsOneWidget);

    await resolver.setHidden(FeatureModuleIds.inventory, true);
    await settle(tester);

    expect(addButton, findsNothing);
    expect(find.text('Add Product'), findsNothing);
  });

  testWidgets('expiry tracking off saves new stock without a date', (
    tester,
  ) async {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await openForm(
      tester,
      prefill: scanned,
      collectionId: 'inv',
      modules: FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (key) => key != 'module_expiry_tracking',
      ),
    );

    await tester.enterText(find.byType(TextFormField).first, 'Oat drink');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await settle(tester);
    await tester.tap(find.text('Dairy').last);
    await settle(tester);
    expect(find.byType(ExpiriesSection), findsNothing);
    await tester.tap(addButton);
    await settle(tester);

    final entries = await entriesOfOwner();
    expect(entries, isNotEmpty);
    expect(entries.every((e) => e.expiryDate == null), isTrue);
  });

  testWidgets('failed validation performs no write', (tester) async {
    await openForm(tester, prefill: scanned, collectionId: 'inv');

    await tester.tap(addButton);
    await settle(tester);

    expect(find.text('Please enter product name'), findsOneWidget);
    expect(personal(), isEmpty);
    expect(await entriesOfOwner(), isEmpty);
  });

  testWidgets('a failed save shows an inline error inside the dialog', (
    tester,
  ) async {
    when(
      () => collectionService.getCollection('inv'),
    ).thenThrow(Exception('offline'));
    await openForm(tester, prefill: scanned, collectionId: 'inv');

    await tester.enterText(find.byType(TextFormField).first, 'Oat drink');
    await tester.tap(addButton);
    await settle(tester);

    final banner = find.byKey(const ValueKey('product-save-error'));
    expect(
      find.descendant(of: find.byType(Dialog), matching: banner),
      findsOneWidget,
    );
    expect(find.text('Could not save the product. Try again.'), findsOneWidget);
    expect(find.textContaining('offline'), findsNothing);
    expect(find.widgetWithText(TextFormField, 'Oat drink'), findsOneWidget);
    expect(reporter.recorded, hasLength(1));
    expect(reporter.recorded.single.$1, isA<Exception>());
    expect(
      reporter.recorded.single.$3,
      'Could not save the product. Try again.',
    );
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

  testWidgets('choosing Dairy pre-fills an estimated expiry', (tester) async {
    await openForm(tester, prefill: scanned, collectionId: 'inv');

    await tester.enterText(find.byType(TextFormField).first, 'Oat drink');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await settle(tester);
    await tester.tap(find.text('Dairy').last);
    await settle(tester);
    await tester.tap(addButton);
    await settle(tester);

    expect(personal().values.single.category, 'dairy');
    final entries = await entriesOfOwner();
    final dated = entries.where((e) => e.expiryDate != null).single;
    final days = dated.expiryDate!
        .difference(DateUtils.dateOnly(DateTime.now()))
        .inDays;
    expect(days, 10);
    expect(dated.estimated, isTrue);
  });

  testWidgets('a removed suggestion stays removed after a category change', (
    tester,
  ) async {
    await openForm(tester, prefill: scanned, collectionId: 'inv');

    await tester.enterText(find.byType(TextFormField).first, 'Oat drink');
    Future<void> choose(String category) async {
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await settle(tester);
      await tester.tap(find.text(category).last);
      await settle(tester);
    }

    await choose('Dairy');
    final remove = find.byIcon(Icons.delete_outline);
    await tester.ensureVisible(remove);
    await settle(tester);
    await tester.tap(remove);
    await settle(tester);
    await choose('Bakery');
    await choose('Dairy');
    await tester.tap(addButton);
    await settle(tester);

    expect(
      (await entriesOfOwner()).where((e) => e.expiryDate != null),
      isEmpty,
    );
  });

  testWidgets(
    'picking a date replaces the suggestion instead of adding stock',
    (tester) async {
      await openForm(tester, prefill: scanned, collectionId: 'inv');

      await tester.enterText(find.byType(TextFormField).first, 'Oat drink');
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await settle(tester);
      await tester.tap(find.text('Dairy').last);
      await settle(tester);
      expect(find.text('Dated stock'), findsOneWidget);
      expect(find.text('Units without a date'), findsOneWidget);
      expect(find.text('Expiries'), findsNothing);
      expect(find.text('Non-expiring Quantity'), findsNothing);
      final add = find.descendant(
        of: find.byType(ExpiriesSection),
        matching: find.byIcon(Icons.add),
      );
      await tester.ensureVisible(add);
      await settle(tester);
      await tester.tap(add);
      await settle(tester);
      await tester.tap(find.text('OK'));
      await settle(tester);
      await tester.tap(addButton);
      await settle(tester);

      final dated = (await entriesOfOwner())
          .where((e) => e.expiryDate != null)
          .single;
      expect(dated.quantity, greaterThan(0));
      expect(dated.estimated, isFalse);
      final saved = personal().values.single;
      expect(saved.id, isNotEmpty);
      expect(dated.product.productId.value, saved.id);
      final stocked = await OwnedStock(inventory).list(userId);
      expect(stocked.single.quantity, greaterThan(0));
      expect(stocked.single.expiries.single.quantity, dated.quantity);
    },
  );

  testWidgets(
    'an undated draft leads with the expiry section before the quantity',
    (tester) async {
      await openForm(tester, prefill: scanned, collectionId: 'inv');

      final expiries = find.byType(ExpiriesSection);
      final quantity = find.byType(QuantitySection);
      expect(expiries, findsOneWidget);
      expect(quantity, findsOneWidget);

      // The expiry section must sit above the quantity section so the date
      // is the first stock field an undated scan offers.
      final expiriesTop = tester.getTopLeft(expiries).dy;
      final quantityTop = tester.getTopLeft(quantity).dy;
      expect(expiriesTop, lessThan(quantityTop));
    },
  );

  testWidgets('without a text-scanning camera Scan Expiry is hidden', (
    tester,
  ) async {
    mockCameras(tester, const []);
    await openForm(tester, prefill: scanned, collectionId: 'inv');

    expect(find.byType(ExpiriesSection), findsOneWidget);
    expect(find.text('Scan Expiry'), findsNothing);
    // The manual date entry stays.
    expect(find.text('Date stock'), findsWidgets);
  });

  testWidgets('with a camera Scan Expiry is offered', (tester) async {
    mockCameras(tester, const [backCamera]);
    await openForm(tester, prefill: scanned, collectionId: 'inv');

    expect(find.text('Scan Expiry'), findsOneWidget);
  });

  testWidgets('desktop platforms hide Scan Expiry', (tester) async {
    mockCameras(tester, const [backCamera]);
    await openForm(tester, prefill: scanned, collectionId: 'inv');

    expect(find.text('Scan Expiry'), findsNothing);
    expect(find.text('Date stock'), findsWidgets);
  }, variant: TargetPlatformVariant.desktop());
}
