// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/dashboard_controller.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/pending_items_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/oauth_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:foodsavr/views/settings_view.dart';
import 'package:foodsavr/widgets/auth/auth_toggle_button.dart';
import 'package:foodsavr/widgets/common/app_navigation_rail.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_collection_repository.dart'; // Explicitly import ICollectionRepository
import 'package:foodsavr/interfaces/i_product_repository.dart';
import 'package:foodsavr/interfaces/i_validator.dart'; // Added IValidator import
import 'package:foodsavr/models/collection_model.dart'; // Added Collection model import
import 'package:foodsavr/models/product_model.dart'; // Added Product model import
import 'package:foodsavr/app/router.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/web_access.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/views/barcode_scan_view.dart';
import 'package:foodsavr/views/auth_view.dart';
import 'package:foodsavr/views/delete_account_view.dart';
import 'package:foodsavr/views/legal_document_view.dart';
import 'package:foodsavr/views/not_found_view.dart';
import 'package:foodsavr/views/web_access_view.dart';
import 'package:foodsavr/services/collection_service.dart'; // Import CollectionService
import 'package:foodsavr/services/barcode_lookup_queue.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/receipt_ingestion_service.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:foodsavr/views/pending_items_view.dart';
import 'package:foodsavr/views/select_products_view.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:foodsavr/views/dashboard_view.dart';
import 'package:foodsavr/views/landing_page_view.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'helpers/fake_receipt_repository.dart';
import 'helpers/feature_modules.dart';
import 'helpers/test_translation_loader.dart';
import 'helpers/fake_waste_insight_generator.dart';
import 'helpers/in_memory_preferences_repository.dart';
import 'support/app_flows.dart';

final _translationLoader = MultiLocaleTestTranslationLoader();

class _MockSecureStorage extends Mock implements SecureStorage {}

class _MockRemoteConfig extends Mock implements FirebaseRemoteConfig {}

class _MockReceiptIngestion extends Mock implements ReceiptIngestionService {}

class _MockIValidatorProduct extends Mock implements IValidator<Product> {}

class _MockIValidatorCollection extends Mock
    implements IValidator<Collection> {}

class _FakeCollectionRepository extends Mock implements ICollectionRepository {}

// Simplified _MockUser and _MockUserCredential
class _MockUser extends Mock implements User {
  @override
  String get uid => 'test_uid';
  @override
  bool get isAnonymous => false;
  @override
  List<UserInfo> get providerData => [];
  @override
  String? get displayName => 'Test User';
  @override
  String? get email => 'test@example.com';
  @override
  String? get photoURL => null;
}

class _MockUserCredential extends Mock implements UserCredential {
  @override
  User? get user => _MockUser();
}

class _FakeProductRepository extends Mock implements IProductRepository {}

class _FakeAuthService implements IAuthService {
  late final StreamController<User?> _controller =
      StreamController<User?>.broadcast(
        onListen: () {
          if (reportsInitialState) {
            _controller.add(_userId != null ? _MockUser() : null);
          }
        },
      );
  String? _userId;

  /// False keeps the auth state unknown, as during a cold start.
  bool reportsInitialState = true;

  void signInForTest(String userId) {
    _userId = userId;
    _controller.add(_MockUser());
  }

  @override
  Stream<User?> get authStateChanges => _controller.stream;

  @override
  User? get currentUser => null;

  @override
  String? getUserId() => _userId == null ? null : _MockUser().uid;
  @override
  Future<UserCredential> signIn({
    required String email,
    required String password,
    bool rememberMe = false,
  }) async {
    signInForTest('test-user');
    return _MockUserCredential();
  }

  @override
  Future<UserCredential> signUp({
    required String email,
    required String password,
  }) async {
    signInForTest('test-user');
    return _MockUserCredential();
  }

  @override
  Future<void> deleteAccount({
    bool reauthenticate = false,
    String? password,
  }) async {
    if (!reauthenticate) {
      throw FirebaseAuthException(code: 'requires-recent-login');
    }
    await signOut();
  }

  @override
  Future<void> signOut() async {
    _userId = null;
    _controller.add(null);
  }

  Future<void> dispose() async {
    await _controller.close();
  }

  @override
  Future<UserCredential> signInWithFacebook() {
    throw UnimplementedError();
  }

  @override
  Future<UserCredential> signInWithGoogle() {
    throw UnimplementedError();
  }

  @override
  Future<UserCredential> signInAsGuest() {
    signInForTest('test-user');
    return Future.value(_MockUserCredential());
  }

  @override
  Future<void> sendPasswordResetEmail(String email) {
    throw UnimplementedError();
  }

  @override
  Future<void> changeEmail({
    required String currentPassword,
    required String newEmail,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> linkPasswordCredential({
    required String email,
    required String password,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> linkGoogleProvider() {
    throw UnimplementedError();
  }

  @override
  Future<void> linkFacebookProvider() {
    throw UnimplementedError();
  }
}

class _TestApp extends StatelessWidget {
  final GoRouter router;

  const _TestApp({required this.router});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      routerConfig: router,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMessageHandler('flutter/lifecycle', (_) async => null);

  group('Auth routing regression', () {
    late _FakeAuthService authService;
    late UserController userController;
    late GoRouter router;
    late _MockIValidatorProduct mockProductValidator;
    late _MockIValidatorCollection mockCollectionValidator;

    setUp(() async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({});
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      await getIt.reset();
      authService = _FakeAuthService();
      mockProductValidator = _MockIValidatorProduct();
      mockCollectionValidator = _MockIValidatorCollection();

      getIt.registerSingleton<SharedPreferencesWithCache>(prefs);
      getIt.registerSingleton<ThemeNotifier>(ThemeNotifier(prefs));
      getIt.registerSingleton<IAuthService>(authService);
      final logger = Logger(level: Level.off);
      getIt.registerSingleton<Logger>(logger);
      getIt.registerSingleton<SyncStatus>(SyncStatus(logger));
      getIt.registerSingleton<BarcodeLookupQueue>(BarcodeLookupQueue.memory());
      final storeStorage = _MockSecureStorage();
      when(() => storeStorage.accountGeneration).thenReturn(0);
      getIt.registerLazySingleton<OAuthController>(
        () => OAuthController(OAuthService(logger, storeStorage), logger),
      );

      userController = UserController(
        authService,
        Logger(level: Level.off),
        translate: (String key) => key,
      );
      router = createAppRouter(authService, userController);
      getIt.registerLazySingleton<ProductService>(
        () => ProductService(
          _FakeProductRepository(),
          mockProductValidator,
          Logger(level: Level.off),
        ),
      );
      getIt.registerSingleton<OwnedStock>(OwnedStock(FakeInventoryApi()));
      final collections = _FakeCollectionRepository();
      when(() => collections.getCollections(any())).thenAnswer((_) async => []);
      getIt.registerLazySingleton<CollectionService>(
        () => CollectionService(
          collections,
          mockCollectionValidator,
          Logger(level: Level.off),
        ),
      );
      getIt.registerFactory<UserController>(
        () => UserController(authService, Logger(level: Level.off)),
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
          Logger(level: Level.off),
        ),
      );
      getIt.registerLazySingleton<DashboardController>(
        () => DashboardController(
          authService,
          getIt<CollectionService>(),
          getIt<CollectionPreferencesController>(),
          FakeReceiptRepository(),
          FakeWasteInsightGenerator(),
          Logger(level: Level.off),
          getIt<OwnedStock>(),
        ),
      );
      registerAppFlows();
    });

    tearDown(() async {
      router.dispose();
      await authService.dispose();
      await getIt.reset();
      rootBundle.clear();
    });

    testWidgets('public routes and deletion sign-in bypass the web code', (
      tester,
    ) async {
      final onError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('A RenderFlex overflowed')) {
          return;
        }
        onError?.call(details);
      };
      addTearDown(() => FlutterError.onError = onError);
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = getIt<SharedPreferencesWithCache>();
      final access = WebAccess('fixture-code', prefs);
      addTearDown(access.dispose);
      router.dispose();
      router = createAppRouter(authService, userController, webAccess: access);
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en'), Locale('nb')],
          path: 'assets/translations',
          assetLoader: _translationLoader,
          fallbackLocale: const Locale('en'),
          child: _TestApp(router: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WebAccessView), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'wrong');
      await tester.pump();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(find.text('That code is incorrect.'), findsOneWidget);

      for (final path in ['/privacy', '/terms']) {
        router.go(path);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(LegalDocumentView), findsOneWidget);
      }
      router.go('/delete-account');
      await tester.pumpAndSettle();
      expect(
        find.text('Sign in to the account you want to delete.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.byType(AuthView), findsOneWidget);

      authService.signInForTest('uid-123');
      await tester.pumpAndSettle();
      expect(find.byType(DeleteAccountView), findsOneWidget);
      expect(find.text('Delete Account'), findsNWidgets(2));

      router.go('/dashboard');
      await tester.pumpAndSettle();
      expect(find.byType(WebAccessView), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'fixture-code');
      await tester.pump();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(find.byType(DashboardView), findsOneWidget);

      router.go('/settings');
      await tester.pumpAndSettle();
      expect(find.byType(AppNavigationRail), findsOneWidget);
      expect(find.widgetWithText(SettingsView, 'BEHAVIOR'), findsOneWidget);

      final remembered = WebAccess('fixture-code', prefs);
      final rotated = WebAccess('new-fixture-code', prefs);
      addTearDown(remembered.dispose);
      addTearDown(rotated.dispose);
      expect(remembered.isLocked, isFalse);
      expect(rotated.isLocked, isTrue);
      expect(remembered.unlock(' fixture-code '), isTrue);
      final spaced = WebAccess(' spaced-code ', prefs);
      addTearDown(spaced.dispose);
      expect(spaced.unlock('spaced-code'), isFalse);
      expect(spaced.unlock(' spaced-code '), isTrue);
      router.go('/delete-account');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Yes, Delete Account'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Your account was deleted.'), findsNothing);
      await tester.tap(find.text('Verify and delete'));
      await tester.pumpAndSettle();
      expect(find.text('Your account was deleted.'), findsOneWidget);
      await tester.tap(find.text('Back to FoodSavr'));
      await tester.pumpAndSettle();
      expect(find.byType(LandingPageView), findsOneWidget);
      expect(find.text('Get started'), findsOneWidget);

      authService.signInForTest('uid-123');
      await tester.pumpAndSettle();
      expect(find.byType(DashboardView), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    String location() => router.routeInformationProvider.value.uri.toString();

    Future<void> pumpRouterApp(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en'), Locale('nb')],
          path: 'assets/translations',
          assetLoader: _translationLoader,
          fallbackLocale: const Locale('en'),
          child: _TestApp(router: router),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('sign-in returns to the requested protected path', (
      tester,
    ) async {
      router.go('/dashboard/my-products?status=expired');
      await pumpRouterApp(tester);

      const returnTo = '/dashboard/my-products?status=expired';
      expect(find.byType(AuthView), findsOneWidget);
      expect(Uri.parse(location()).queryParameters['returnTo'], returnTo);

      // Switching to sign-up keeps the requested path.
      final toggle = find.byType(AuthToggleButton);
      await tester.ensureVisible(toggle);
      await tester.tap(
        find.descendant(of: toggle, matching: find.byType(TextButton)),
      );
      await tester.pumpAndSettle();
      expect(Uri.parse(location()).queryParameters, {
        'mode': 'signup',
        'returnTo': returnTo,
      });

      authService.signInForTest('uid-123');
      await tester.pumpAndSettle();
      expect(location(), returnTo);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final returnTo in [
      '//evil.example/settings',
      'http://evil.example/settings',
      r'/\evil.example',
      '/auth?returnTo=/auth',
    ]) {
      testWidgets('sign-in ignores the return path $returnTo', (tester) async {
        router.go(
          Uri(
            path: '/auth',
            queryParameters: {'returnTo': returnTo},
          ).toString(),
        );
        await pumpRouterApp(tester);

        authService.signInForTest('uid-123');
        await tester.pumpAndSettle();
        expect(location(), '/dashboard');
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('a remote kill switch redirects away from the open scanner', (
      tester,
    ) async {
      registerFallbackValue(
        RemoteConfigSettings(
          fetchTimeout: Duration.zero,
          minimumFetchInterval: Duration.zero,
        ),
      );
      final catalog = bundledCatalog();
      final defaults = catalog.remoteConfigDefaults(production: false);
      final server = {...defaults};
      final updates = StreamController<RemoteConfigUpdate>.broadcast();
      addTearDown(updates.close);
      final remoteConfig = _MockRemoteConfig();
      when(() => remoteConfig.setDefaults(any())).thenAnswer((_) async {});
      when(remoteConfig.ensureInitialized).thenAnswer((_) async {});
      when(
        () => remoteConfig.setConfigSettings(any()),
      ).thenAnswer((_) async {});
      when(remoteConfig.fetchAndActivate).thenAnswer((_) async => true);
      when(remoteConfig.activate).thenAnswer((_) async => true);
      when(() => remoteConfig.getBool(any())).thenAnswer(
        (invocation) =>
            server[invocation.positionalArguments.single as String]!,
      );
      when(
        () => remoteConfig.onConfigUpdated,
      ).thenAnswer((_) => updates.stream);
      final remote = FeatureModuleRemoteConfig(
        remoteConfig,
        defaults,
        Logger(level: Level.off),
      );
      final resolver = FeatureModuleResolver(
        catalog,
        remote,
        getIt<PreferencesController>(),
      );
      // Disposed after the router in tearDown, which still listens to it.
      getIt.registerSingleton<FeatureModuleResolver>(
        resolver,
        dispose: (resolver) {
          resolver.dispose();
          remote.dispose();
        },
      );
      await remote.start();
      router.dispose();
      router = createAppRouter(
        authService,
        userController,
        featureModules: resolver,
      );
      authService.signInForTest('uid-123');
      await pumpRouterApp(tester);
      unawaited(router.push<Object>('/barcode-scan'));
      // The scanner's camera spinner never settles, so frames are pumped.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BarcodeScanView), findsOneWidget);

      server['module_barcode_scan'] = false;
      updates.add(RemoteConfigUpdate({'module_barcode_scan'}));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      expect(resolver.isEnabled(FeatureModuleIds.barcodeScan), isFalse);
      expect(find.byType(BarcodeScanView), findsNothing);
      expect(location(), '/dashboard');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'barcode scan hides expiry-first while expiry tracking is off',
      (tester) async {
        final preferences = getIt<PreferencesController>();
        final resolver = bundledResolver(
          preferences,
          off: {'module_expiry_tracking'},
        );
        getIt.registerSingleton<FeatureModuleResolver>(
          resolver,
          dispose: (resolver) => resolver.dispose(),
        );
        router.dispose();
        router = createAppRouter(
          authService,
          userController,
          featureModules: resolver,
        );
        authService.signInForTest('uid-123');
        await pumpRouterApp(tester);
        unawaited(router.push<Object>('/barcode-scan'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(find.byType(BarcodeScanView), findsOneWidget);
        expect(find.text('Add without barcode'), findsOneWidget);
        expect(find.text('Start with the expiry date'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    for (final (key, path) in [
      ('module_shopping_lists', '/shopping-lists'),
      ('module_activity', '/dashboard/activity'),
      ('module_basic_insights', '/dashboard/waste'),
      ('module_receipt_scan', '/pending-items'),
    ]) {
      testWidgets('$path redirects while $key is off', (tester) async {
        final preferences = getIt<PreferencesController>();
        final resolver = bundledResolver(preferences, off: {key});
        getIt.registerSingleton<FeatureModuleResolver>(
          resolver,
          dispose: (resolver) => resolver.dispose(),
        );
        router.dispose();
        router = createAppRouter(
          authService,
          userController,
          featureModules: resolver,
        );
        authService.signInForTest('uid-123');
        await pumpRouterApp(tester);

        router.go(path);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(location(), '/dashboard', reason: path);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    for (final path in ['/my-inventory', '/dashboard/my-products']) {
      testWidgets('$path stays while module_inventory is off', (tester) async {
        final preferences = getIt<PreferencesController>();
        final resolver = bundledResolver(
          preferences,
          off: {'module_inventory'},
        );
        getIt.registerSingleton<FeatureModuleResolver>(
          resolver,
          dispose: (resolver) => resolver.dispose(),
        );
        router.dispose();
        router = createAppRouter(
          authService,
          userController,
          featureModules: resolver,
        );
        authService.signInForTest('uid-123');
        await pumpRouterApp(tester);

        router.go(path);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(location(), path, reason: path);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets(
      'barcode scan redirects while module_barcode_scan is already off',
      (tester) async {
        final preferences = getIt<PreferencesController>();
        final resolver = bundledResolver(
          preferences,
          off: {'module_barcode_scan'},
        );
        getIt.registerSingleton<FeatureModuleResolver>(
          resolver,
          dispose: (resolver) => resolver.dispose(),
        );
        router.dispose();
        router = createAppRouter(
          authService,
          userController,
          featureModules: resolver,
        );
        authService.signInForTest('uid-123');
        await pumpRouterApp(tester);

        router.go('/barcode-scan');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(location(), '/dashboard');
        expect(find.byType(BarcodeScanView), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'an open pending review closes when receipt scanning turns off',
      (tester) async {
        registerFallbackValue(
          RemoteConfigSettings(
            fetchTimeout: Duration.zero,
            minimumFetchInterval: Duration.zero,
          ),
        );
        final catalog = bundledCatalog();
        final defaults = catalog.remoteConfigDefaults(production: false);
        final server = {...defaults};
        final updates = StreamController<RemoteConfigUpdate>.broadcast();
        addTearDown(updates.close);
        final remoteConfig = _MockRemoteConfig();
        when(() => remoteConfig.setDefaults(any())).thenAnswer((_) async {});
        when(remoteConfig.ensureInitialized).thenAnswer((_) async {});
        when(
          () => remoteConfig.setConfigSettings(any()),
        ).thenAnswer((_) async {});
        when(remoteConfig.fetchAndActivate).thenAnswer((_) async => true);
        when(remoteConfig.activate).thenAnswer((_) async => true);
        when(() => remoteConfig.getBool(any())).thenAnswer(
          (invocation) =>
              server[invocation.positionalArguments.single as String]!,
        );
        when(
          () => remoteConfig.onConfigUpdated,
        ).thenAnswer((_) => updates.stream);
        final remote = FeatureModuleRemoteConfig(
          remoteConfig,
          defaults,
          Logger(level: Level.off),
        );
        final resolver = FeatureModuleResolver(
          catalog,
          remote,
          getIt<PreferencesController>(),
        );
        getIt.registerSingleton<FeatureModuleResolver>(
          resolver,
          dispose: (resolver) {
            resolver.dispose();
            remote.dispose();
          },
        );
        await remote.start();
        getIt.registerSingleton<PendingItemsController>(
          PendingItemsController(
            _MockReceiptIngestion(),
            getIt<ProductService>(),
            FakeReceiptRepository(),
            Logger(level: Level.off),
          ),
        );
        router.dispose();
        router = createAppRouter(
          authService,
          userController,
          featureModules: resolver,
        );
        authService.signInForTest('uid-123');
        await pumpRouterApp(tester);
        unawaited(router.push<Object>('/pending-items'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(PendingItemsView), findsOneWidget);

        server['module_receipt_scan'] = false;
        updates.add(RemoteConfigUpdate({'module_receipt_scan'}));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }

        expect(resolver.isEnabled(FeatureModuleIds.receiptScan), isFalse);
        expect(find.byType(PendingItemsView), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('an open transfer picker closes when transfers turn off', (
      tester,
    ) async {
      registerFallbackValue(
        RemoteConfigSettings(
          fetchTimeout: Duration.zero,
          minimumFetchInterval: Duration.zero,
        ),
      );
      final catalog = bundledCatalog();
      final defaults = catalog.remoteConfigDefaults(production: false);
      final server = {...defaults};
      final updates = StreamController<RemoteConfigUpdate>.broadcast();
      addTearDown(updates.close);
      final remoteConfig = _MockRemoteConfig();
      when(() => remoteConfig.setDefaults(any())).thenAnswer((_) async {});
      when(remoteConfig.ensureInitialized).thenAnswer((_) async {});
      when(
        () => remoteConfig.setConfigSettings(any()),
      ).thenAnswer((_) async {});
      when(remoteConfig.fetchAndActivate).thenAnswer((_) async => true);
      when(remoteConfig.activate).thenAnswer((_) async => true);
      when(() => remoteConfig.getBool(any())).thenAnswer(
        (invocation) =>
            server[invocation.positionalArguments.single as String]!,
      );
      when(
        () => remoteConfig.onConfigUpdated,
      ).thenAnswer((_) => updates.stream);
      final remote = FeatureModuleRemoteConfig(
        remoteConfig,
        defaults,
        Logger(level: Level.off),
      );
      final resolver = FeatureModuleResolver(
        catalog,
        remote,
        getIt<PreferencesController>(),
      );
      getIt.registerSingleton<FeatureModuleResolver>(
        resolver,
        dispose: (resolver) {
          resolver.dispose();
          remote.dispose();
        },
      );
      await remote.start();
      router.dispose();
      router = createAppRouter(
        authService,
        userController,
        featureModules: resolver,
      );
      authService.signInForTest('uid-123');
      await pumpRouterApp(tester);
      unawaited(
        router.push<Object>(
          '/select-products',
          extra: const {
            'fromLocationId': 'inv-1',
            'toLocationId': 'inv-2',
            'fromLocationName': 'Fridge',
            'toLocationName': 'Pantry',
          },
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SelectProductsView), findsOneWidget);

      server['module_transfers'] = false;
      updates.add(RemoteConfigUpdate({'module_transfers'}));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      expect(resolver.isEnabled(FeatureModuleIds.transfers), isFalse);
      expect(find.byType(SelectProductsView), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('signing out of a protected page shows the landing page', (
      tester,
    ) async {
      authService.signInForTest('uid-123');
      await pumpRouterApp(tester);
      router.go('/settings');
      await tester.pumpAndSettle();

      await authService.signOut();
      await tester.pumpAndSettle();
      expect(location(), '/');
      expect(find.byType(LandingPageView), findsOneWidget);

      // A later signed-out visit keeps the path again.
      router.go('/settings');
      await tester.pumpAndSettle();
      expect(location(), '/auth?returnTo=%2Fsettings');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final signedIn in [false, true]) {
      final who = signedIn ? 'signed in' : 'signed out';
      final home = signedIn ? DashboardView : LandingPageView;

      testWidgets('an unknown path shows not-found with a way home, $who', (
        tester,
      ) async {
        if (signedIn) authService.signInForTest('uid-123');
        router.go('/does-not-exist');
        await pumpRouterApp(tester);

        expect(find.byType(NotFoundView), findsOneWidget);
        expect(location(), '/does-not-exist');
        expect(find.text('Page not found'), findsOneWidget);

        await tester.tap(find.text('Go to the home page'));
        await tester.pumpAndSettle();
        expect(find.byType(home), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('a deep-linked legal modal opens over its page, $who', (
        tester,
      ) async {
        if (signedIn) authService.signInForTest('uid-123');
        router.go('/legal/privacy');
        await pumpRouterApp(tester);

        expect(find.byType(LegalDocumentView), findsOneWidget);
        expect(find.byType(home), findsOneWidget);
        expect(location(), '/legal/privacy');
        expect(
          find.byKey(const ValueKey('url_modal_standalone_scrim')),
          findsNothing,
        );

        await tester.tap(find.byKey(const ValueKey('url_modal_close_icon')));
        await tester.pumpAndSettle();
        expect(find.byType(LegalDocumentView), findsNothing);
        expect(find.byType(home), findsOneWidget);
        expect(location(), signedIn ? '/dashboard' : '/');
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('a cold start places the legal modal once auth is known', (
      tester,
    ) async {
      final slowAuth = _FakeAuthService()..reportsInitialState = false;
      addTearDown(slowAuth.dispose);
      final slowController = UserController(slowAuth, getIt<Logger>());
      router.dispose();
      router = createAppRouter(slowAuth, slowController);
      router.go('/legal/terms');
      await pumpRouterApp(tester);

      expect(find.byType(LegalDocumentView), findsOneWidget);
      expect(find.byType(LandingPageView), findsNothing);

      await slowAuth.signOut();
      await tester.pumpAndSettle();
      expect(find.byType(LegalDocumentView), findsOneWidget);
      expect(find.byType(LandingPageView), findsOneWidget);
      expect(location(), '/legal/terms');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a disposed router ignores later auth changes', (tester) async {
      final slowAuth = _FakeAuthService()..reportsInitialState = false;
      addTearDown(slowAuth.dispose);
      final slowController = UserController(slowAuth, getIt<Logger>());
      router.dispose();
      router = createAppRouter(slowAuth, slowController)..go('/legal/terms');
      await pumpRouterApp(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      router.dispose();
      // A fresh router for tearDown, which disposes `router`.
      router = createAppRouter(authService, userController);

      await slowAuth.signOut();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'canonical paths, legacy aliases, and # hash URLs open legal and delete-account modals',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        router.dispose();
        router = createAppRouter(
          authService,
          userController,
          initialUri: Uri.parse('https://lettmat.app/#/legal/terms'),
        );

        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translationLoader,
            fallbackLocale: const Locale('en'),
            child: _TestApp(router: router),
          ),
        );
        await tester.pumpAndSettle();

        expect(router.routeInformationProvider.value.uri.path, '/legal/terms');
        expect(find.byType(LegalDocumentView), findsOneWidget);

        for (final (input, expectedPath, isLegal) in const [
          ('/legal/privacy', '/legal/privacy', true),
          ('/privacy', '/legal/privacy', true),
          ('/#/legal/privacy', '/legal/privacy', true),
          ('/#/privacy', '/legal/privacy', true),
          ('/legal/terms', '/legal/terms', true),
          ('/terms', '/legal/terms', true),
          ('/#/terms', '/legal/terms', true),
          ('/account/delete', '/account/delete', false),
          ('/delete-account', '/account/delete', false),
          ('/#/account/delete', '/account/delete', false),
          ('/#/delete-account', '/account/delete', false),
        ]) {
          router.go(input);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(
            router.routeInformationProvider.value.uri.path,
            expectedPath,
            reason: 'input $input should resolve to $expectedPath',
          );
          if (isLegal) {
            expect(find.byType(LegalDocumentView), findsOneWidget);
          } else {
            expect(find.byType(DeleteAccountView), findsOneWidget);
          }
          expect(find.byType(Dialog), findsOneWidget);
        }

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });

  tearDownAll(() {
    messenger.setMockMessageHandler('flutter/lifecycle', null);
  });
}
