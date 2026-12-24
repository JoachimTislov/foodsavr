import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/app/router.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/dashboard_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/loyalty_cards_controller.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_card_store.dart';
import 'package:foodsavr/features/loyalty_cards/widgets/ean13_barcode_widget.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:foodsavr/features/third_party_integration/services/oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_collection_repository.dart';
import 'package:foodsavr/interfaces/i_product_repository.dart';
import 'package:foodsavr/interfaces/i_validator.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/routes/loyalty_deep_link.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_lookup_queue.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:foodsavr/views/loyalty_cards_view.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/fake_receipt_repository.dart';
import '../helpers/fake_waste_insight_generator.dart';
import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../helpers/test_translation_loader.dart';
import '../support/app_flows.dart';

class _MockUser extends Mock implements User {
  @override
  String get uid => 'user-1';

  @override
  bool get isAnonymous => false;

  @override
  List<UserInfo> get providerData => const [];

  @override
  String? get displayName => 'Test User';

  @override
  String? get email => 'test@example.com';

  @override
  String? get photoURL => null;
}

class _FakeAuthService implements IAuthService {
  late final StreamController<User?> _controller =
      StreamController<User?>.broadcast(
        onListen: () {
          _controller.add(userId == null ? null : _MockUser());
        },
      );
  String? userId;

  void setSignedIn(String? id) {
    userId = id;
    _controller.add(id == null ? null : _MockUser());
  }

  @override
  Stream<User?> get authStateChanges => _controller.stream;

  @override
  User? get currentUser => userId == null ? null : _MockUser();

  @override
  String? getUserId() => userId;

  Future<void> dispose() async {
    await _controller.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBffClient implements IIntegrationBffClient {
  @override
  bool isConfigured = true;

  @override
  Uri? get baseUri => Uri.parse('https://bff.example.com');

  @override
  Future<List<BffConnectionStatus>> listConnections() async => const [
    BffConnectionStatus(
      sourceId: 'rema',
      state: BffConnectionState.connected,
      capabilities: {SourceCapability.loyaltyCode},
    ),
    BffConnectionStatus(
      sourceId: 'coop',
      state: BffConnectionState.connected,
      capabilities: {SourceCapability.loyaltyCode},
    ),
  ];

  @override
  Future<CapabilitiesSnapshot> fetchCapabilities() async =>
      CapabilitiesSnapshot.empty(DateTime.utc(2026));

  @override
  Future<LoyaltyCodePayload> fetchLoyaltyCode(
    String sourceId, {
    LoyaltyCodeMode? mode,
  }) async => LoyaltyCodePayload(
    sourceId: sourceId,
    chainName: sourceId == 'coop' ? 'Coop' : 'Rema 1000',
    format: LoyaltyCodeFormat.ean13,
    value: sourceId == 'coop' ? '7038010000010' : '4006381333931',
    mode: LoyaltyCodeMode.staticOffline,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockSecureStorage extends Mock implements SecureStorage {}

class _MockIValidatorProduct extends Mock implements IValidator<Product> {}

class _MockIValidatorCollection extends Mock
    implements IValidator<Collection> {}

class _FakeCollectionRepository extends Mock implements ICollectionRepository {}

class _FakeProductRepository extends Mock implements IProductRepository {}

void main() {
  late TestTranslationLoader translationLoader;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    translationLoader = TestTranslationLoader();
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    EasyLocalization.logger.enableBuildModes = [];
    EasyLocalization.logger.enableLevels = [];
    await EasyLocalization.ensureInitialized();
  });

  group('resolveLoyaltyCardsDeepLink', () {
    test('normalizes foodsavr://cards and /cards URIs', () {
      expect(
        resolveLoyaltyCardsDeepLink(Uri.parse('foodsavr://cards')),
        '/cards',
      );
      expect(
        resolveLoyaltyCardsDeepLink(Uri.parse('foodsavr://cards?source=rema')),
        '/cards?source=rema',
      );
      expect(
        resolveLoyaltyCardsDeepLink(
          Uri.parse('foodsavr://cards?card=manual-1'),
        ),
        '/cards?card=manual-1',
      );
      expect(
        resolveLoyaltyCardsDeepLink(Uri.parse('/cards?source=trumf')),
        '/cards?source=trumf',
      );
      expect(resolveLoyaltyCardsDeepLink(Uri.parse('/cards')), '/cards');
    });

    test('returns null for unrelated URIs', () {
      expect(
        resolveLoyaltyCardsDeepLink(Uri.parse('https://example.com/cards')),
        isNull,
      );
      expect(
        resolveLoyaltyCardsDeepLink(Uri.parse('foodsavr://oauth/callback')),
        isNull,
      );
      expect(resolveLoyaltyCardsDeepLink(Uri.parse('/dashboard')), isNull);
      expect(resolveLoyaltyCardsDeepLink(Uri.parse('/settings')), isNull);
    });
  });

  group('loyalty deep-link routing', () {
    late _FakeAuthService authService;
    late UserController userController;
    late InMemoryLocalKeyValueStore localStore;
    late LoyaltyCardStore cardStore;
    GoRouter? router;

    setUp(() async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({});
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      SharedPreferences.setMockInitialValues({});
      await getIt.reset();

      final logger = Logger(level: Level.off);
      authService = _FakeAuthService();
      userController = UserController(
        authService,
        logger,
        translate: (key) => key,
      );
      localStore = InMemoryLocalKeyValueStore();
      cardStore = LoyaltyCardStore(localStore);
      final bffClient = _FakeBffClient();

      getIt.registerSingleton<SharedPreferencesWithCache>(prefs);
      getIt.registerSingleton<ThemeNotifier>(ThemeNotifier(prefs));
      getIt.registerSingleton<IAuthService>(authService);
      getIt.registerSingleton<Logger>(logger);
      getIt.registerSingleton<SyncStatus>(SyncStatus(logger));
      getIt.registerSingleton<BarcodeLookupQueue>(BarcodeLookupQueue.memory());
      final secureStorage = _MockSecureStorage();
      when(() => secureStorage.accountGeneration).thenReturn(0);
      getIt.registerLazySingleton<OAuthController>(
        () => OAuthController(OAuthService(logger, secureStorage), logger),
      );
      getIt.registerLazySingleton<ProductService>(
        () => ProductService(
          _FakeProductRepository(),
          _MockIValidatorProduct(),
          logger,
        ),
      );
      getIt.registerSingleton<OwnedStock>(OwnedStock(FakeInventoryApi()));
      final collections = _FakeCollectionRepository();
      when(() => collections.getCollections(any())).thenAnswer((_) async => []);
      getIt.registerLazySingleton<CollectionService>(
        () =>
            CollectionService(collections, _MockIValidatorCollection(), logger),
      );
      getIt.registerFactory<UserController>(
        () => UserController(authService, logger, translate: (key) => key),
      );
      getIt.registerLazySingleton<PreferencesController>(
        () => PreferencesController(
          authService,
          InMemoryPreferencesRepository(),
          logger,
        ),
      );
      getIt.registerLazySingleton<CollectionPreferencesController>(
        () => CollectionPreferencesController(
          getIt<PreferencesController>(),
          getIt<CollectionService>(),
          logger,
        ),
      );
      getIt.registerLazySingleton<DashboardController>(
        () => DashboardController(
          authService,
          getIt<CollectionService>(),
          getIt<CollectionPreferencesController>(),
          FakeReceiptRepository(),
          FakeWasteInsightGenerator(),
          logger,
          getIt<OwnedStock>(),
        ),
      );
      getIt.registerFactory<LoyaltyCardsController>(
        () => LoyaltyCardsController(
          authService,
          cardStore,
          bffClient,
          const IntegrationAvailabilityEvaluator(),
          SourceAdapterRegistry(const []),
          logger,
        ),
      );
      registerAppFlows();
    });

    tearDown(() async {
      router?.dispose();
      router = null;
      userController.dispose();
      await authService.dispose();
      await getIt.reset();
    });

    Future<void> pumpRouter(
      WidgetTester tester, {
      Set<String> disabledModules = const {},
    }) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final resolver = bundledResolver(
        getIt<PreferencesController>(),
        off: disabledModules,
      );
      getIt.registerSingleton<FeatureModuleResolver>(
        resolver,
        dispose: (r) => r.dispose(),
      );
      router = createAppRouter(
        authService,
        userController,
        featureModules: resolver,
      );

      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en')],
          path: 'assets/translations',
          assetLoader: translationLoader,
          fallbackLocale: const Locale('en'),
          startLocale: const Locale('en'),
          saveLocale: false,
          child: Builder(
            builder: (context) => MaterialApp.router(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              routerConfig: router,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'signed-in foodsavr://cards?source=... and ?card=... open LoyaltyCardsView on the selected card',
      (tester) async {
        await cardStore.cacheStaticCode(
          'user-1',
          'rema',
          'Rema 1000',
          const LoyaltyCodePayload(
            sourceId: 'rema',
            chainName: 'Rema 1000',
            format: LoyaltyCodeFormat.ean13,
            value: '4006381333931',
            mode: LoyaltyCodeMode.staticOffline,
          ),
        );
        await cardStore.cacheStaticCode(
          'user-1',
          'coop',
          'Coop',
          const LoyaltyCodePayload(
            sourceId: 'coop',
            chainName: 'Coop',
            format: LoyaltyCodeFormat.ean13,
            value: '7038010000010',
            mode: LoyaltyCodeMode.staticOffline,
          ),
        );

        authService.setSignedIn('user-1');
        await pumpRouter(tester);

        router!.go('foodsavr://cards?source=coop');
        await tester.pumpAndSettle();

        expect(
          router!.routeInformationProvider.value.uri.toString(),
          '/cards?source=coop',
        );
        expect(find.byType(LoyaltyCardsView), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (w) => w is Ean13BarcodeWidget && w.digits == '7038010000010',
          ),
          findsOneWidget,
        );
        expect(find.text('Coop'), findsWidgets);

        router!.go('foodsavr://cards?source=rema');
        await tester.pumpAndSettle();

        expect(
          router!.routeInformationProvider.value.uri.toString(),
          '/cards?source=rema',
        );
        expect(
          find.byWidgetPredicate(
            (w) => w is Ean13BarcodeWidget && w.digits == '4006381333931',
          ),
          findsOneWidget,
        );
        expect(find.text('Rema 1000'), findsWidgets);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'signed-out foodsavr://cards?source=rema preserves returnTo through /auth',
      (tester) async {
        await pumpRouter(tester);

        router!.go('foodsavr://cards?source=rema');
        await tester.pumpAndSettle();

        expect(
          router!.routeInformationProvider.value.uri.toString(),
          '/auth?returnTo=%2Fcards%3Fsource%3Drema',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'redirects to /dashboard when module_loyalty_cards is disabled',
      (tester) async {
        authService.setSignedIn('user-1');
        await pumpRouter(tester, disabledModules: {'module_loyalty_cards'});

        router!.go('foodsavr://cards?source=rema');
        await tester.pumpAndSettle();

        expect(router!.routeInformationProvider.value.uri.path, '/dashboard');
        expect(find.byType(LoyaltyCardsView), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}
