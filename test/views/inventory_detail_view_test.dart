import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:foodsavr/views/collection_detail_view.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/feature_modules.dart';
import '../helpers/test_translation_loader.dart';
import '../support/app_flows.dart';
import '../support/fake_product_repository.dart';

class _MockCollectionService extends Mock implements CollectionService {}

class _MockAuthService extends Mock implements IAuthService {}

class _FakePreferences extends ChangeNotifier
    implements CollectionPreferencesController {
  @override
  int get expiringSoonDays => 6;

  @override
  bool moveBoughtImmediately = false;

  @override
  Future<String?> resolveDefaultInventoryId({String? userId}) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const userId = 'user-1';
  const milk = Product(
    id: 'milk',
    name: 'Milk',
    description: '',
    userId: userId,
  );
  const inventory = Collection(
    id: 'inv-1',
    name: 'Fridge',
    productIds: ['milk'],
    userId: userId,
  );

  late TestTranslationLoader translations;
  late FakeProductRepository repository;
  late _MockCollectionService collections;
  late FakeInventoryApi domainInventory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(
      const Collection(id: 'x', name: 'x', productIds: [], userId: 'u'),
    );
    translations = TestTranslationLoader();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
  });

  setUp(() async {
    await getIt.reset();
    SharedPreferences.setMockInitialValues({});
    repository = FakeProductRepository([milk]);
    collections = _MockCollectionService();
    domainInventory = FakeInventoryApi();
    when(
      () => collections.getCollection('inv-1'),
    ).thenAnswer((_) async => inventory);
    when(
      () => collections.loadContents(any()),
    ).thenAnswer((_) async => (inventory, [milk]));

    final auth = _MockAuthService();
    when(auth.getUserId).thenReturn(userId);
    getIt
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<ProductService>(
        ProductService(
          repository,
          ProductModelValidator(),
          Logger(level: Level.off),
        ),
      )
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<CollectionPreferencesController>(_FakePreferences());
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  Future<void> pumpInventory(
    WidgetTester tester, {
    FeatureModuleRegistry? modules,
    FeatureModuleResolver? resolver,
  }) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const home = CollectionDetailView(collection: inventory);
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
            home: resolver != null
                ? FeatureModuleResolverScope(resolver: resolver, child: home)
                : modules == null
                ? home
                : FeatureModuleScope(modules: modules, child: home),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Two entries of one product with different expiry dates and a second
  /// product's entry: the state #712's first criteria describe.
  Future<void> seedEntries() async {
    const owner = OwnerId(userId);
    const milkSnapshot = ProductSnapshot(
      productId: ProductId('milk'),
      name: 'Milk',
    );
    await domainInventory.addEntry(
      owner,
      product: milkSnapshot,
      quantity: 1,
      operationId: const OperationId('seed-expired'),
      expiryDate: DateTime.utc(2026, 12, 1),
      locationId: 'inv-1',
    );
    await domainInventory.addEntry(
      owner,
      product: milkSnapshot,
      quantity: 2,
      operationId: const OperationId('seed-fresh'),
      expiryDate: DateTime.utc(2027, 1, 15),
      locationId: 'inv-1',
    );
  }

  testWidgets('without the domain registered the legacy view stays', (
    tester,
  ) async {
    await pumpInventory(tester);

    expect(find.text('Independent entries'), findsNothing);
    expect(find.text('Milk'), findsOneWidget);
  });

  testWidgets(
    'independent entries are listed with entry-only copy without duplicating legacy cards',
    (tester) async {
      await seedEntries();
      getIt.registerSingleton<InventoryApi>(domainInventory);
      await pumpInventory(tester);

      expect(find.text('Independent entries'), findsOneWidget);
      // Two Milk batches coexist, each with its own identity (#712 AC 1), and
      // the legacy Milk card is not duplicated underneath.
      expect(find.text('Milk'), findsNWidgets(2));
      // The copy spells out that a discard never deletes the registration.
      expect(
        find.textContaining('never deletes the product registration'),
        findsOneWidget,
      );
      expect(
        find.byTooltip(
          'Discard this entry only — the product registration stays',
        ),
        findsNWidgets(2),
      );
      expect(
        find.byTooltip('Consume one unit of this entry only'),
        findsNWidgets(2),
      );
    },
  );

  testWidgets(
    'entries without a locationId or in another location do not leak into this inventory',
    (tester) async {
      await seedEntries();
      await domainInventory.addEntry(
        const OwnerId(userId),
        product: const ProductSnapshot(
          productId: ProductId('eggs'),
          name: 'Eggs',
        ),
        quantity: 6,
        operationId: const OperationId('seed-unassigned'),
      );
      await domainInventory.addEntry(
        const OwnerId(userId),
        product: const ProductSnapshot(
          productId: ProductId('pasta'),
          name: 'Pasta',
        ),
        quantity: 1,
        operationId: const OperationId('seed-other-location'),
        locationId: 'inv-2',
      );
      getIt.registerSingleton<InventoryApi>(domainInventory);
      await pumpInventory(tester);

      expect(find.text('Milk'), findsNWidgets(2));
      expect(find.text('Eggs'), findsNothing);
      expect(find.text('Pasta'), findsNothing);
    },
  );

  testWidgets(
    'when OwnedStock is registered items render once without the duplicate Independent entries section',
    (tester) async {
      await seedEntries();
      await domainInventory.addEntry(
        const OwnerId(userId),
        product: const ProductSnapshot(
          productId: ProductId('eggs'),
          name: 'Eggs',
        ),
        quantity: 6,
        operationId: const OperationId('seed-unassigned'),
      );
      getIt
        ..registerSingleton<InventoryApi>(domainInventory)
        ..registerSingleton<OwnedStock>(OwnedStock(domainInventory));
      await pumpInventory(tester);

      expect(find.text('Independent entries'), findsNothing);
      expect(find.text('Milk'), findsOneWidget);
      expect(find.text('Eggs'), findsNothing);
    },
  );

  testWidgets('discarding one expired entry leaves the rest intact', (
    tester,
  ) async {
    await seedEntries();
    getIt.registerSingleton<InventoryApi>(domainInventory);
    await pumpInventory(tester);

    final discard = find.byTooltip(
      'Discard this entry only — the product registration stays',
    );
    await tester.tap(discard.first);
    await tester.pumpAndSettle();

    // The confirmation names the entry-only effect (#712 ACs 1-3).
    expect(find.text('Discard this entry?'), findsOneWidget);
    expect(
      find.textContaining(
        'product registration and other entries of the same product stay',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Discard entry'));
    await tester.pumpAndSettle();

    final entries = await domainInventory.listEntries(const OwnerId(userId));
    final milkEntries =
        entries
            .where((entry) => entry.product.productId.value == 'milk')
            .toList()
          ..sort((a, b) => a.quantity.compareTo(b.quantity));
    // Only the discarded entry lost its unit; the fresh batch kept both.
    expect(milkEntries.first.quantity, 0);
    expect(milkEntries.last.quantity, 2);
    // The legacy product registration is untouched (#712 AC 3).
    expect(repository.products, hasLength(1));
    expect(repository.products.single.id, 'milk');
    expect(
      repository.products.single.toJson().containsKey('nonExpiringQuantity'),
      isFalse,
    );
  });

  testWidgets('consuming one entry never touches the other batch', (
    tester,
  ) async {
    await seedEntries();
    getIt.registerSingleton<InventoryApi>(domainInventory);
    await pumpInventory(tester);

    await tester.tap(
      find.byTooltip('Consume one unit of this entry only').first,
    );
    await tester.pumpAndSettle();

    final entries = await domainInventory.listEntries(const OwnerId(userId));
    final quantities =
        entries
            .where((entry) => entry.product.productId.value == 'milk')
            .map((entry) => entry.quantity)
            .toList()
          ..sort();
    // The consumed batch lost its only unit; the other batch kept both.
    expect(quantities, [0, 2]);
  });

  testWidgets(
    'hides register-owned button once inventory holds more than 3 items even when productIds is empty (#683)',
    (tester) async {
      const emptyIdsInventory = Collection(
        id: 'inv-empty-ids',
        name: 'Pantry',
        productIds: [],
        userId: userId,
      );
      final fourProducts = [
        for (var i = 1; i <= 4; i++)
          Product(
            id: 'item-$i',
            name: 'Item $i',
            description: '',
            userId: userId,
          ),
      ];
      when(
        () => collections.getCollection('inv-empty-ids'),
      ).thenAnswer((_) async => emptyIdsInventory);
      when(
        () => collections.loadContents(emptyIdsInventory),
      ).thenAnswer((_) async => (emptyIdsInventory, fourProducts));

      tester.view.physicalSize = const Size(800, 1400);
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
              home: const CollectionDetailView(collection: emptyIdsInventory),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Register what you already have'), findsNothing);
    },
  );

  testWidgets('expiry tracking off hides expiry sort and filters', (
    tester,
  ) async {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pumpInventory(
      tester,
      modules: FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (key) => key != 'module_expiry_tracking',
      ),
    );

    expect(find.text('Expires Soon'), findsNothing);
    expect(find.text('Expired'), findsNothing);
    expect(find.text('Fresh'), findsNothing);
    await tester.tap(find.byTooltip('Sort products'));
    await tester.pumpAndSettle();
    expect(find.text('Soonest expiry'), findsNothing);
    expect(find.text('Name'), findsOneWidget);
  });

  testWidgets(
    'expiry tracking off keeps stock visible under a leftover expired filter',
    (tester) async {
      const owner = OwnerId(userId);
      await domainInventory.addEntry(
        owner,
        product: const ProductSnapshot(
          productId: ProductId('milk'),
          name: 'Milk',
        ),
        quantity: 1,
        operationId: const OperationId('seed-fresh'),
        expiryDate: DateTime.utc(2027, 1, 15),
        locationId: 'inv-1',
      );
      getIt
        ..registerSingleton<InventoryApi>(domainInventory)
        ..registerSingleton<OwnedStock>(OwnedStock(domainInventory));
      SharedPreferences.setMockInitialValues({
        'listQuery.collection.$userId.inv-1': jsonEncode({
          'status': 'expired',
          'sort': 'original',
        }),
      });
      await pumpInventory(
        tester,
        modules: FeatureModuleRegistry.parse(
          File(featureModuleCatalogAsset).readAsStringSync(),
          remoteEnabled: (key) => key != 'module_expiry_tracking',
        ),
      );

      expect(find.text('Milk'), findsOneWidget);
    },
  );

  testWidgets('expiry tracking off hides select by status', (tester) async {
    await pumpInventory(
      tester,
      modules: FeatureModuleRegistry.parse(
        File(featureModuleCatalogAsset).readAsStringSync(),
        remoteEnabled: (key) => key != 'module_expiry_tracking',
      ),
    );

    await tester.longPress(find.text('Milk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Select all'), findsOneWidget);
    expect(find.byTooltip('Select by status'), findsNothing);
  });

  testWidgets('inventory off keeps stored stock and hides writes', (
    tester,
  ) async {
    await seedEntries();
    getIt.registerSingleton<InventoryApi>(domainInventory);
    await pumpInventory(
      tester,
      modules: FeatureModuleRegistry.parse(
        File(featureModuleCatalogAsset).readAsStringSync(),
        remoteEnabled: (key) => key != 'module_inventory',
      ),
    );

    expect(find.text('Fridge'), findsOneWidget);
    expect(find.text('Milk'), findsWidgets);
    expect(find.text('Register what you already have'), findsNothing);
    expect(find.byTooltip('Add Product'), findsNothing);
    expect(find.byTooltip('Consume one unit of this entry only'), findsNothing);
    expect(
      find.byTooltip(
        'Discard this entry only — the product registration stays',
      ),
      findsNothing,
    );
  });

  testWidgets(
    'inventory off hides Move on an open selection and keeps Delete',
    (tester) async {
      final resolver = liveResolver();
      await pumpInventory(tester, resolver: resolver);

      await tester.longPress(find.text('Milk'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Move to…'), findsOneWidget);
      expect(find.byTooltip('Delete'), findsOneWidget);

      await resolver.setHidden(FeatureModuleIds.inventory, true);
      await tester.pumpAndSettle();

      expect(find.text('Fridge'), findsOneWidget);
      expect(find.text('Milk'), findsWidgets);
      expect(find.byTooltip('Move to…'), findsNothing);
      expect(find.byTooltip('Delete'), findsOneWidget);
    },
  );

  testWidgets(
    'discard writes nothing when inventory turns off while the dialog is open',
    (tester) async {
      await seedEntries();
      getIt.registerSingleton<InventoryApi>(domainInventory);
      final resolver = liveResolver();
      await pumpInventory(tester, resolver: resolver);

      await tester.tap(
        find
            .byTooltip(
              'Discard this entry only — the product registration stays',
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Discard this entry?'), findsOneWidget);

      await resolver.setHidden(FeatureModuleIds.inventory, true);
      await tester.pump();
      expect(find.text('Discard this entry?'), findsOneWidget);
      await tester.tap(find.text('Discard entry'));
      await tester.pump();

      final entries = await domainInventory.listEntries(const OwnerId(userId));
      expect(entries.fold<int>(0, (sum, entry) => sum + entry.quantity), 3);
    },
  );
}
