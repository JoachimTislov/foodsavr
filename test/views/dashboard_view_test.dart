import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/dashboard_controller.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/suggestions/api.dart';
import 'package:foodsavr/domains/suggestions/testing.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/startup_loader.dart';
import 'package:foodsavr/views/batch_expiry_view.dart';
import 'package:foodsavr/views/collection_detail_view.dart';
import 'package:foodsavr/views/dashboard_view.dart';
import 'package:foodsavr/widgets/collection/account_kickstart_card.dart';
import 'package:foodsavr/widgets/collection/collection_card.dart';
import 'package:foodsavr/widgets/collection/collection_kickstart_card.dart';
import 'package:foodsavr/widgets/common/dismissible_banner.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_collections_section.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_insights_section.dart';
import 'package:foodsavr/widgets/dashboard/expired_items_section.dart';
import 'package:foodsavr/widgets/dashboard/expiring_item_card.dart';
import 'package:foodsavr/widgets/dashboard/expiring_soon_section.dart';
import 'package:foodsavr/widgets/dashboard/insight_tile.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/fake_receipt_repository.dart';
import '../helpers/fake_waste_insight_generator.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../helpers/test_translation_loader.dart';
import '../support/app_flows.dart';

class _Auth extends Mock implements IAuthService {}

class _Products extends Mock implements ProductService {}

class _Collections extends Mock implements CollectionService {}

class _OAuth extends Mock implements IOAuthService {}

class _Rows extends OwnedStock {
  _Rows(this.rows) : super(FakeInventoryApi());

  final List<StockedProduct> rows;

  @override
  Future<List<StockedProduct>> list(
    String? userId, {
    bool forceRefresh = false,
  }) async => rows;
}

class _PendingRows extends OwnedStock {
  _PendingRows(this.pending) : super(FakeInventoryApi());

  final Future<List<StockedProduct>> pending;

  @override
  Future<List<StockedProduct>> list(
    String? userId, {
    bool forceRefresh = false,
  }) => pending;
}

StockedProduct _expiringIn(String id, int days) {
  final now = DateTime.now();
  return StockedProduct(
    product: Product(
      id: id,
      name: 'Product $id',
      description: '',
      userId: 'user',
    ),
    expiries: [
      ExpiryEntry(
        quantity: 1,
        expirationDate: DateTime(now.year, now.month, now.day + days),
      ),
    ],
  );
}

void main() {
  late Map<String, TestTranslationLoader> translations;
  late _Products products;
  late _Collections collections;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(CollectionType.inventory);
    registerFallbackValue(Provider.coop);
    registerFallbackValue(
      const Collection(id: '', name: '', productIds: [], userId: ''),
    );
    translations = {
      'en': TestTranslationLoader(),
      'nb': TestTranslationLoader('nb'),
    };
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    EasyLocalization.logger.enableLevels = [];
    await initializeDateFormatting('en', null);
    await EasyLocalization.ensureInitialized();
  });

  setUp(() async {
    await getIt.reset();
    final auth = _Auth();
    when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
    when(() => auth.getUserId()).thenReturn('user');
    products = _Products();

    // A started account; the empty one is covered by the kickstart tests.
    when(() => products.getProducts('user')).thenAnswer(
      (_) async => [
        const Product(id: 'p', name: 'Rice', description: '', userId: 'user'),
      ],
    );
    collections = _Collections();
    when(
      () => collections.getCollectionsForUser('user', type: any(named: 'type')),
    ).thenAnswer((_) async => []);
    final preferences = PreferencesController(
      auth,
      InMemoryPreferencesRepository(),
      Logger(level: Level.off),
    );
    final domainPreferences = CollectionPreferencesController(
      preferences,
      collections,
      Logger(level: Level.off),
    );
    getIt
      ..registerSingleton<PreferencesController>(preferences)
      ..registerSingleton<CollectionPreferencesController>(domainPreferences)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<ProductService>(products)
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<DashboardController>(
        DashboardController(
          auth,
          collections,
          domainPreferences,
          FakeReceiptRepository(),
          FakeWasteInsightGenerator(),
          Logger(level: Level.off),
          _Rows(const [
            StockedProduct(
              product: Product(
                id: 'p',
                name: 'Rice',
                description: '',
                userId: 'user',
              ),
              nonExpiringQuantity: 1,
            ),
          ]),
        ),
      )
      ..registerSingleton<IntakeReceiptLineTracker>(
        SessionReceiptLineTracker(),
      );
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  void showStock(List<StockedProduct> rows) {
    final previous = getIt<DashboardController>();
    getIt.unregister<DashboardController>();
    previous.dispose();
    getIt.registerSingleton<DashboardController>(
      DashboardController(
        getIt<IAuthService>(),
        collections,
        getIt<CollectionPreferencesController>(),
        FakeReceiptRepository(),
        FakeWasteInsightGenerator(),
        Logger(level: Level.off),
        _Rows(rows),
      ),
    );
  }

  Future<void> pump(
    WidgetTester tester, {
    ThemeMode? mode,
    Locale locale = const Locale('en'),
    double width = 400,
    double textScale = 0.3,
    FeatureModuleRegistry? modules,
  }) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: [locale],
        startLocale: locale,
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: translations[locale.languageCode]!,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            themeMode: mode,
            theme: ThemeData(colorSchemeSeed: const Color(0xFF13C8EC)),
            darkTheme: ThemeData(
              colorSchemeSeed: const Color(0xFF13C8EC),
              brightness: Brightness.dark,
            ),
            home: modules == null
                ? const Scaffold(body: DashboardView())
                : FeatureModuleScope(
                    modules: modules,
                    child: const Scaffold(body: DashboardView()),
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('keeps the startup loader until the first data renders', (
    tester,
  ) async {
    var dismissals = 0;
    getIt.registerSingleton<StartupLoaderGate>(
      StartupLoaderGate.withDismiss(() => dismissals++),
    );
    final loading = Completer<List<StockedProduct>>();
    final previous = getIt<DashboardController>();
    getIt.unregister<DashboardController>();
    previous.dispose();
    getIt.registerSingleton<DashboardController>(
      DashboardController(
        getIt<IAuthService>(),
        collections,
        getIt<CollectionPreferencesController>(),
        FakeReceiptRepository(),
        FakeWasteInsightGenerator(),
        Logger(level: Level.off),
        _PendingRows(loading.future),
      ),
    );
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: translations['en']!,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: const Scaffold(body: DashboardView()),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(dismissals, 0);

    loading.complete(const []);
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(dismissals, 1);
  });

  testWidgets('upcoming card shows expired status once its entries expire', (
    tester,
  ) async {
    // The only entry has expired, so it belongs with the expired cards.
    showStock([_expiringIn('stale', -1)]);

    await pump(tester);

    expect(
      find.descendant(
        of: find.byType(ExpiredItemsSection),
        matching: find.text('Expired 1 day ago'),
      ),
      findsOneWidget,
    );
  });

  for (final width in [400.0, 1280.0]) {
    testWidgets(
      'renders expired items without a banner above the Expired section at $width px',
      (tester) async {
        showStock([_expiringIn('stale', -1)]);

        await pump(tester, width: width);

        expect(find.byType(ExpiredItemsSection), findsOneWidget);
        expect(find.byType(DismissibleBanner), findsNothing);
      },
    );
  }

  testWidgets('shows expired items, oldest first, above expiring soon', (
    tester,
  ) async {
    final mixed = _expiringIn('mixed', -1).copyWith(
      expiries: [
        ..._expiringIn('past', -1).expiries,
        ..._expiringIn('later', 4).expiries,
        ..._expiringIn('tomorrow', 1).expiries,
      ],
    );
    // -7 days is the oldest expiry still shown (the 7-day cutoff hides more).
    showStock([_expiringIn('ten', -7), mixed, _expiringIn('three', 3)]);

    await pump(tester);

    final expiredCards = find.descendant(
      of: find.byType(ExpiredItemsSection),
      matching: find.byType(ExpiringItemCard),
    );
    expect(expiredCards, findsNWidgets(2));
    expect(
      find.descendant(
        of: expiredCards.first,
        matching: find.text('Product ten'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: expiredCards.last,
        matching: find.text('Expired 1 day ago'),
      ),
      findsOneWidget,
    );
    final soonCards = find.descendant(
      of: find.byType(ExpiringSoonSection),
      matching: find.byType(ExpiringItemCard),
    );
    expect(soonCards, findsNWidgets(2));
    expect(find.text('Product mixed'), findsNWidgets(2));
    expect(
      find.descendant(of: soonCards.first, matching: find.text('1d remaining')),
      findsOneWidget,
    );
    expect(find.text('2'), findsWidgets);
    expect(
      find.descendant(
        of: find.byType(ExpiringSoonSection),
        matching: find.text('Product three'),
      ),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.byType(ExpiredItemsSection)).dy,
      lessThan(tester.getTopLeft(find.byType(ExpiringSoonSection)).dy),
    );
  });

  for (final (language, count, countLabel, daysLabel) in [
    ('en', 1, '1 expired item', 'Expired 1 day ago'),
    ('en', 2, '2 expired items', 'Expired 2 days ago'),
    ('nb', 1, '1 utgått produkt', 'Utgått for 1 dag siden'),
    ('nb', 2, '2 utgåtte produkter', 'Utgått for 2 dager siden'),
  ]) {
    testWidgets('pluralizes expired count and days for $count in $language', (
      tester,
    ) async {
      showStock([
        if (count == 2) _expiringIn('older', -3),
        _expiringIn('old', -count),
      ]);
      await pump(tester, locale: Locale(language));

      expect(find.bySemanticsLabel(countLabel), findsOneWidget);
      expect(find.text(daysLabel), findsOneWidget);
    });
  }

  testWidgets('expiry labels wrap at narrow widths and 2x text', (
    tester,
  ) async {
    showStock([_expiringIn('ancient', -7)]);
    await pump(tester, width: 320, textScale: 2);

    expect(tester.takeException(), isNull);
    expect(find.text('Expired 7 days ago'), findsOneWidget);
  });

  testWidgets('hides products expired more than 7 days', (tester) async {
    showStock([_expiringIn('old', -8), _expiringIn('recent', -1)]);
    await pump(tester);

    expect(find.text('Product old'), findsNothing);
    expect(find.text('Product recent'), findsOneWidget);
  });

  testWidgets('hides the expired section when nothing has expired', (
    tester,
  ) async {
    await pump(tester);

    expect(find.byType(ExpiredItemsSection), findsNothing);
    expect(find.text('Expired'), findsNothing);
    expect(find.byType(ExpiringItemCard), findsNothing);
  });

  testWidgets('empty expiry window omits the use-soon nudge', (tester) async {
    await pump(tester);

    expect(find.byType(ExpiringSoonSection), findsNothing);
    expect(find.text('Expiring soon'), findsNothing);
    expect(find.textContaining('nothing expiring'), findsNothing);
    expect(find.textContaining('go shop'), findsNothing);
  });

  testWidgets(
    'use-first path shows soonest-first items above insights and hides shopping suggestions',
    (tester) async {
      showStock([_expiringIn('bread', 5), _expiringIn('milk', 1)]);
      getIt.registerSingleton<SuggestionsApi>(
        FakeSuggestionsApi()
          ..suggestionsByOwner['user'] = [
            const ShoppingSuggestion(
              product: ProductSnapshot(
                productId: ProductId('p-rice'),
                name: 'Rice',
              ),
              suggestedQuantity: 1,
              reason: ShoppingSuggestionReason.depleted,
              score: 1,
            ),
          ],
      );
      await pump(tester);

      expect(find.text('Expiring soon'), findsOneWidget);
      expect(find.text('Suggested for your shopping list'), findsNothing);
      expect(find.text('Rice ×1'), findsNothing);
      final soonCards = find.descendant(
        of: find.byType(ExpiringSoonSection),
        matching: find.byType(ExpiringItemCard),
      );
      expect(soonCards, findsNWidgets(2));
      expect(
        find.descendant(
          of: soonCards.first,
          matching: find.text('Product milk'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.byType(ExpiringSoonSection)).dy,
        lessThan(tester.getTopLeft(find.byType(DashboardInsightsSection)).dy),
      );
      verifyNever(() => collections.addProductToCollection(any(), any()));
    },
  );

  void stubCollections() {
    const stored = [
      Collection(
        id: 'fridge',
        name: 'Fridge',
        productIds: ['a', 'b'],
        userId: 'user',
      ),
      Collection(
        id: 'weekend',
        name: 'Weekend',
        productIds: ['c'],
        userId: 'user',
        type: CollectionType.shoppingList,
      ),
    ];
    when(
      () => collections.getCollectionsForUser('user', type: any(named: 'type')),
    ).thenAnswer((_) async => stored);
    when(() => collections.getCollection(any())).thenAnswer(
      (call) async => stored.firstWhere(
        (collection) => collection.id == call.positionalArguments.single,
        orElse: () => stored.first,
      ),
    );
    when(
      () => collections.resolveCounts('user', stored),
    ).thenAnswer((_) async => {'fridge': 7, 'weekend': 3});
  }

  Finder section(CollectionType type) => find.byWidgetPredicate(
    (widget) => widget is DashboardCollectionsSection && widget.type == type,
  );

  for (final width in [390.0, 1280.0]) {
    testWidgets('lists inventories and shopping lists at $width px', (
      tester,
    ) async {
      stubCollections();

      await pump(tester, width: width);

      expect(tester.takeException(), isNull);
      for (final (type, title, name, count, addTooltip) in [
        (
          CollectionType.inventory,
          'My Inventory',
          'Fridge',
          '7 items',
          'Add Inventory',
        ),
        (
          CollectionType.shoppingList,
          'Shopping List',
          'Weekend',
          '3 items',
          'Add Shopping List',
        ),
      ]) {
        for (final text in [title, name, count]) {
          expect(
            find.descendant(of: section(type), matching: find.text(text)),
            findsWidgets,
          );
        }
        expect(
          find.descendant(
            of: section(type),
            matching: find.byType(CollectionCard),
          ),
          findsOneWidget,
        );
        expect(find.byTooltip(addTooltip), findsOneWidget);
      }
      expect(find.byType(CollectionKickstartCard), findsNothing);
      expect(find.byType(AccountKickstartCard), findsNothing);
    });
  }

  for (final (addTooltip, type) in [
    ('Add Inventory', CollectionType.inventory),
    ('Add Shopping List', CollectionType.shoppingList),
  ]) {
    testWidgets('the $addTooltip button creates a collection', (tester) async {
      stubCollections();
      when(
        () => collections.createWithDefaultName(
          any(),
          any(),
          baseName: any(named: 'baseName'),
        ),
      ).thenThrow(StateError('offline'));
      await pump(tester);

      await tester.ensureVisible(find.byTooltip(addTooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(addTooltip));
      await tester.pumpAndSettle();

      verify(
        () => collections.createWithDefaultName(
          'user',
          type,
          baseName: any(named: 'baseName'),
        ),
      ).called(1);
    });
  }

  testWidgets('tapping a collection opens its detail view', (tester) async {
    stubCollections();
    when(() => collections.resolveContents(any())).thenAnswer(
      (call) async => (
        call.positionalArguments.single as Collection,
        <Product>[],
        authoritative: true,
      ),
    );
    when(() => collections.loadContents(any())).thenAnswer(
      (call) async =>
          (call.positionalArguments.single as Collection, <Product>[]),
    );
    await pump(tester);

    await tester.ensureVisible(find.text('Weekend'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Weekend'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<CollectionDetailView>(find.byType(CollectionDetailView))
          .collection
          .id,
      'weekend',
    );
  });

  testWidgets('each empty section shows its own kickstart', (tester) async {
    await pump(tester);

    for (final (type, title) in [
      (CollectionType.inventory, "You don't have an inventory yet"),
      (CollectionType.shoppingList, "You don't have a shopping list yet"),
    ]) {
      expect(
        find.descendant(of: section(type), matching: find.text(title)),
        findsOneWidget,
      );
    }
    expect(find.byType(CollectionCard), findsNothing);
    // A started account is not welcomed again.
    expect(find.byType(AccountKickstartCard), findsNothing);
  });

  testWidgets('inventory off keeps stored inventories and hides writes', (
    tester,
  ) async {
    stubCollections();
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pump(
      tester,
      modules: FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (key) => key != 'module_inventory',
      ),
    );

    expect(find.text('My data'), findsOneWidget);
    expect(find.text('Rice'), findsOneWidget);
    expect(find.byTooltip('Add Inventory'), findsNothing);
    expect(find.text('Add Product'), findsNothing);
    expect(find.text('Export stored data (JSON)'), findsOneWidget);
    expect(find.text('Settings'), findsWidgets);
  });

  testWidgets('expiry tracking off hides expiry lists and registration', (
    tester,
  ) async {
    showStock([_expiringIn('old', -3), _expiringIn('soon', 2)]);
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pump(
      tester,
      modules: FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (key) => key != 'module_expiry_tracking',
      ),
    );

    expect(find.byType(ExpiredItemsSection), findsNothing);
    expect(find.byType(ExpiringSoonSection), findsNothing);
    expect(find.text('Date stock'), findsNothing);
  });

  testWidgets(
    'empty dashboard hides registration while expiry tracking is off',
    (tester) async {
      showStock(const []);
      final catalog = File(featureModuleCatalogAsset).readAsStringSync();
      await pump(
        tester,
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => key != 'module_expiry_tracking',
        ),
      );

      expect(find.byType(AccountKickstartCard), findsOneWidget);
      expect(find.text('Register what you already have'), findsNothing);
    },
  );

  testWidgets('Date stock opens the batch expiry session', (tester) async {
    await pump(tester, textScale: 0.5);

    await tester.tap(find.text('Date stock'));
    await tester.pumpAndSettle();

    expect(find.byType(BatchExpiryView), findsOneWidget);
  });

  testWidgets('renders the expired section in dark mode', (tester) async {
    showStock([_expiringIn('old', -3)]);
    await pump(tester, mode: ThemeMode.dark);

    expect(find.text('Expired'), findsWidgets);
    expect(find.text('Expired 3 days ago'), findsOneWidget);
  });

  testWidgets(
    'hides Loyalty Cards tile unless a store is connected on a compact layout',
    (tester) async {
      await pump(tester);
      expect(
        find.byKey(const Key('dashboard_loyalty_cards_tile')),
        findsNothing,
      );

      final catalog = File(featureModuleCatalogAsset).readAsStringSync();
      await pump(
        tester,
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => key != 'module_loyalty_cards',
        ),
      );
      expect(
        find.byKey(const Key('dashboard_loyalty_cards_tile')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'shows Loyalty Cards tile on a compact layout when a store is connected',
    (tester) async {
      final oauth = _OAuth();
      when(() => oauth.signedInAccount).thenReturn('user');
      when(() => oauth.signedInSession).thenReturn(('user', 1));
      when(() => oauth.getConnection(any())).thenAnswer(
        (invocation) async =>
            invocation.positionalArguments.single == Provider.trumf
            ? Connection(
                sourceId: 'trumf',
                accessToken: 'token',
                refreshToken: 'token',
                accessTokenExpiration: DateTime.now().add(
                  const Duration(hours: 1),
                ),
              )
            : const Connection(sourceId: 'coop'),
      );
      getIt.registerSingleton<OAuthController>(
        OAuthController(oauth, Logger(level: Level.off)),
      );

      await pump(tester);
      expect(
        find.byKey(const Key('dashboard_loyalty_cards_tile')),
        findsOneWidget,
      );

      await pump(tester, width: 1280);
      expect(
        find.byKey(const Key('dashboard_loyalty_cards_tile')),
        findsNothing,
      );
    },
  );

  FeatureModuleRegistry modulesOff(Set<String> remoteKeys) {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    return FeatureModuleRegistry.parse(
      catalog,
      remoteEnabled: (key) => !remoteKeys.contains(key),
    );
  }

  const moduleIds = [
    'inventoryData',
    'dataPortability',
    'inventory',
    'shoppingLists',
    'expiryTracking',
    'receiptScan',
    'basicInsights',
  ];

  testWidgets('zero-data first run hides insight tiles', (tester) async {
    showStock(const []);
    await pump(tester);

    expect(find.byType(AccountKickstartCard), findsOneWidget);
    expect(find.byType(DashboardInsightsSection), findsNothing);
    expect(find.byType(InsightTile), findsNothing);
    expect(find.text('0 items tracked · pick where to start'), findsOneWidget);
  });

  /// Reports [present] as whether the device has a camera.
  void mockCameras(WidgetTester tester, {required bool present}) {
    const channel = MethodChannel('plugins.flutter.io/camera');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        if (present)
          {'name': 'back', 'lensFacing': 'back', 'sensorOrientation': 90},
      ],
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

  testWidgets('an empty account offers the kickstart scan with a camera', (
    tester,
  ) async {
    mockCameras(tester, present: true);
    showStock(const []);
    await pump(tester);

    expect(find.byType(AccountKickstartCard), findsOneWidget);
    expect(find.text('Scan a receipt'), findsOneWidget);
  });

  testWidgets('an empty account without a camera hides the kickstart scan', (
    tester,
  ) async {
    mockCameras(tester, present: false);
    showStock(const []);
    await pump(tester);

    expect(find.byType(AccountKickstartCard), findsOneWidget);
    expect(find.text('Scan a receipt'), findsNothing);
    // The non-camera kickstart actions stay.
    expect(find.text('Add one product'), findsOneWidget);
    expect(find.text('Paste a shopping list'), findsOneWidget);
  });

  testWidgets(
    'all-off read-only shows stored items, delete, JSON export, and Settings',
    (tester) async {
      stubCollections();
      when(
        () => products.deleteProduct(any(), userId: any(named: 'userId')),
      ).thenAnswer((_) async {});
      await pump(
        tester,
        modules: modulesOff({
          'module_inventory',
          'module_shopping_lists',
          'module_expiry_tracking',
          'module_receipt_scan',
          'module_activity',
          'module_basic_insights',
          'module_auto_shopping_list',
          'module_shared_catalog',
          'module_barcode_scan',
          'module_transfers',
          'module_purchase_history',
          'module_store_purchase_sync',
          'module_loyalty_cards',
        }),
      );

      expect(find.text('My data'), findsOneWidget);
      expect(find.text('Rice'), findsOneWidget);
      expect(find.text('Settings'), findsWidgets);
      expect(find.text('Export stored data (JSON)'), findsOneWidget);
      expect(find.byTooltip('Delete Product'), findsOneWidget);
      expect(find.text('Add Product'), findsNothing);
      expect(find.byType(DashboardInsightsSection), findsNothing);
      for (final id in moduleIds) {
        expect(find.textContaining(id), findsNothing);
      }

      await tester.tap(find.byTooltip('Delete Product'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete Product').last);
      await tester.pumpAndSettle();
      verify(() => products.deleteProduct('p', userId: 'user')).called(1);
    },
  );

  testWidgets('empty all-off offers Settings and hides kickstarters', (
    tester,
  ) async {
    showStock(const []);
    await pump(
      tester,
      modules: modulesOff({
        'module_inventory',
        'module_shopping_lists',
        'module_expiry_tracking',
        'module_receipt_scan',
        'module_activity',
        'module_basic_insights',
      }),
    );

    expect(find.text('My data'), findsOneWidget);
    expect(find.text('0 stored items'), findsWidgets);
    expect(find.text('Open Settings'), findsOneWidget);
    expect(find.byType(AccountKickstartCard), findsNothing);
    expect(find.byType(DashboardInsightsSection), findsNothing);
  });

  testWidgets('partial modules cite product and shopping counts', (
    tester,
  ) async {
    stubCollections();
    await pump(
      tester,
      modules: modulesOff({'module_expiry_tracking', 'module_receipt_scan'}),
    );

    expect(find.textContaining('3 to buy'), findsOneWidget);
    expect(find.text('Fridge'), findsOneWidget);
    expect(find.text('Weekend'), findsOneWidget);
    expect(find.byType(ExpiredItemsSection), findsNothing);
    expect(find.text('Scan Receipt'), findsNothing);
  });

  testWidgets('subtitle cites an expiring item and its date', (tester) async {
    showStock([_expiringIn('milk', 0)]);
    await pump(tester);

    expect(find.textContaining('Product milk today'), findsOneWidget);
  });

  for (final width in [390.0, 768.0, 1280.0]) {
    testWidgets('A12 states render without overflow at $width px', (
      tester,
    ) async {
      stubCollections();
      for (final modules in [
        null,
        modulesOff({'module_expiry_tracking', 'module_receipt_scan'}),
        modulesOff({
          'module_shopping_lists',
          'module_expiry_tracking',
          'module_receipt_scan',
          'module_activity',
          'module_basic_insights',
        }),
        modulesOff({
          'module_inventory',
          'module_shopping_lists',
          'module_expiry_tracking',
          'module_receipt_scan',
          'module_basic_insights',
        }),
      ]) {
        await pump(tester, width: width, modules: modules);
        expect(tester.takeException(), isNull);
      }

      showStock(const []);
      await pump(tester, width: width);
      expect(tester.takeException(), isNull);
      await pump(
        tester,
        width: width,
        modules: modulesOff({
          'module_inventory',
          'module_shopping_lists',
          'module_expiry_tracking',
          'module_receipt_scan',
          'module_basic_insights',
        }),
      );
      expect(tester.takeException(), isNull);
    });
  }
}
