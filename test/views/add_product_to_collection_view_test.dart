import 'package:easy_localization/easy_localization.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/src/firestore_catalog_api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/history/src/firestore_history_api.dart';
import 'package:foodsavr/domains/history/src/firestore_opener.dart';
import 'package:foodsavr/domains/history/src/history_event_subscriber.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/src/firestore_inventory_api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'dart:io';

import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_error_reporter.dart';
import 'package:foodsavr/platform/events/domain_event_bus.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/repositories/collection_repository.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/views/add_product_to_collection_view.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/widgets/product/product_icon.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/feature_modules.dart';
import '../support/catalog_stubs.dart';
import '../helpers/test_translation_loader.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _MockCollectionService extends Mock implements CollectionService {}

class _SecondAddFailsInventoryApi extends FakeInventoryApi {
  var _addCount = 0;

  @override
  Future<InventoryEntry> addEntry(
    OwnerId ownerId, {
    required ProductSnapshot product,
    required int quantity,
    required OperationId operationId,
    DateTime? expiryDate,
    bool estimated = false,
    bool? estimatedFromHistory,
    DateTime? registeredAt,
    String? locationId,
    String? notes,
    List<String> tags = const [],
  }) {
    _addCount++;
    if (_addCount >= 2) {
      return Future.error(StateError('Entry write failed'));
    }
    return super.addEntry(
      ownerId,
      product: product,
      quantity: quantity,
      operationId: operationId,
      expiryDate: expiryDate,
      estimated: estimated,
      estimatedFromHistory: estimatedFromHistory,
      registeredAt: registeredAt,
      locationId: locationId,
      notes: notes,
      tags: tags,
    );
  }
}

class _RecordingErrorReporter implements IErrorReporter {
  final List<({Object error, String? reason})> errors = [];

  @override
  String get name => 'recording';

  @override
  bool get isEnabled => true;

  @override
  Future<void> recordError(
    Object error,
    StackTrace? stack, {
    String? reason,
    bool fatal = false,
    Map<String, Object?> context = const {},
  }) async {
    errors.add((error: error, reason: reason));
  }

  @override
  Future<void> recordFlutterError(
    FlutterErrorDetails details, {
    bool fatal = false,
  }) async {
    errors.add((error: details.exception, reason: null));
  }
}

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

  Future<void> openSheet(WidgetTester tester) async {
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
  }

  testWidgets('groups Your products and Essentials with search and 2-tap add', (
    tester,
  ) async {
    await openSheet(tester);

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

  testWidgets(
    'failed collection save leaves no orphaned inventory or catalog copy and reports error',
    (tester) async {
      final reporter = _RecordingErrorReporter();
      getIt.registerSingleton<UserErrors>(
        UserErrors(Logger(level: Level.off), reporter),
      );
      when(
        () => collectionService.addProductsToCollection(any(), any()),
      ).thenThrow(StateError('Product is unavailable'));

      await openSheet(tester);

      await tester.tap(find.text('Oat Barista'));
      await tester.tap(find.text('Apples'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 2 items'));
      await tester.pumpAndSettle();

      // No inventory entry was written before collection save succeeded.
      expect(await inventory.listEntries(owner), isEmpty);
      // Adopted personal catalog copy for the essential was rolled back.
      final personal = await catalog.listPersonal(owner);
      expect(personal.map((e) => e.id), ['personal-oat']);
      // Error reporter received the failure and modal renders collection.saveError inline.
      expect(reporter.errors, hasLength(1));
      expect(
        find.text('Could not save the collection. Try again.'),
        findsOneWidget,
      );
      expect(find.text('Error loading data'), findsNothing);

      // Tapping a selection clears the error banner before retrying.
      await tester.tap(find.text('Oat Barista'));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not save the collection. Try again.'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'failed inventory entry write reverts earlier entries, membership, and catalog copy',
    (tester) async {
      final reporter = _RecordingErrorReporter();
      final flakyInventory = _SecondAddFailsInventoryApi();
      when(
        () => collectionService.removeProductFromCollection(any(), any()),
      ).thenAnswer((_) async {});
      getIt
        ..unregister<InventoryEntryApi>()
        ..registerSingleton<InventoryApi>(flakyInventory)
        ..registerSingleton<InventoryEntryApi>(flakyInventory)
        ..registerSingleton<UserErrors>(
          UserErrors(Logger(level: Level.off), reporter),
        );

      await openSheet(tester);

      await tester.tap(find.text('Oat Barista'));
      await tester.tap(find.text('Apples'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 2 items'));
      await tester.pumpAndSettle();

      // First entry was reverted via InventoryApi.revertEffect; no units remain.
      expect(flakyInventory.revertCalls, hasLength(1));
      expect(flakyInventory.stockOf(const ProductId('personal-oat')), 0);
      // Both attached products were removed from the collection.
      verify(
        () => collectionService.removeProductFromCollection(
          'shop-1',
          'personal-oat',
        ),
      ).called(1);
      verify(
        () => collectionService.removeProductFromCollection('shop-1', any()),
      ).called(1);
      // Adopted essential catalog copy was rolled back.
      final personal = await catalog.listPersonal(owner);
      expect(personal.map((e) => e.id), ['personal-oat']);
      expect(reporter.errors, hasLength(1));
      expect(
        find.text('Could not save the collection. Try again.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'adds user-created personal catalog product through real repository and event bus',
    (tester) async {
      final gated = FakeFirebaseFirestore();
      final realHistory = FirestoreHistoryApi(
        FixedFirestoreOpener(gated),
        InMemoryLocalKeyValueStore(),
      );
      final bus = InMemoryDomainEventBus(
        subscribers: [HistoryEventSubscriber(realHistory)],
      );
      final events = <DomainEvent>[];
      bus.subscribe((event) async => events.add(event));

      final realCatalog = FirestoreCatalogApi.withRegistry(
        gated,
        CatalogLookupRegistry([EmptyCatalogLookup()]),
      );
      final created = await realCatalog.savePersonal(
        const CatalogEntry(
          id: '',
          ownerId: owner,
          name: 'Homemade Rye',
          category: 'bakery',
        ),
      );

      final repo = CollectionRepository(
        gated,
        SyncStatus(Logger(level: Level.off)),
        catalog: realCatalog,
      );
      final realCollections = CollectionService(
        repo,
        PassThroughCollectionValidator(),
        Logger(level: Level.off),
      );
      await gated.collection('collections').doc('shop-1').set({
        'id': 'shop-1',
        'name': 'Shopping List',
        'userId': userId,
        'type': CollectionType.shoppingList.name,
        'productIds': <String>[],
        'membershipRevision': 0,
      });

      final realInventory = FirestoreInventoryApi(gated, eventBus: bus);
      final reporter = _RecordingErrorReporter();

      getIt
        ..unregister<CatalogApi>()
        ..unregister<InventoryEntryApi>()
        ..unregister<CollectionService>()
        ..registerSingleton<CatalogApi>(realCatalog)
        ..registerSingleton<InventoryEntryApi>(realInventory)
        ..registerSingleton<CollectionService>(realCollections)
        ..registerSingleton<UserErrors>(
          UserErrors(Logger(level: Level.off), reporter),
        );

      await openSheet(tester);
      await tester.tap(find.text('Homemade Rye'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 1 item'));
      await tester.pumpAndSettle();

      expect(reporter.errors, isEmpty);
      expect(find.text('Homemade Rye'), findsNothing); // sheet closed
      final updated = (await realCollections.getCollection('shop-1'))!;
      expect(updated.productIds, [created.id]);
      final entries = await realInventory.listEntries(owner);
      expect(entries, hasLength(1));
      expect(entries.single.product.productId.value, created.id);
      expect(events.whereType<StockAdded>(), hasLength(1));
    },
  );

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
