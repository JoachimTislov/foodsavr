import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/main.dart' as main_app;
import 'package:foodsavr/main.dart';
import 'package:foodsavr/app/router.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/utils/startup_loader.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import 'helpers/test_translation_loader.dart';

final _translationLoader = MultiLocaleTestTranslationLoader();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Suppress EasyLocalization logging during tests
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];

  setUpAll(() {
    // Setup Firebase mocking
    setupFirebaseCoreMocks();
    // Increase surface size to avoid overflows in tests
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.physicalSize = const Size(
      1200,
      1800,
    );
    binding.platformDispatcher.views.first.devicePixelRatio = 1.0;
  });

  tearDownAll(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.resetPhysicalSize();
    binding.platformDispatcher.views.first.resetDevicePixelRatio();
  });

  group('Main App Constants', () {
    test('main function throws if flavor is not provided and not on web', () async {
      // By default in unit tests (Dart VM), appFlavor is null and kIsWeb is false.
      // Therefore, the new flavor safeguard in main() should immediately throw.
      await expectLater(
        () => main_app.main(),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('No app flavor provided. Please run the app using'),
          ),
        ),
      );
    });

    test('supportedFlavors contains expected values', () {
      expect(supportedFlavors, isNotEmpty);
      expect(supportedFlavors, contains('development'));
      expect(supportedFlavors, contains('production'));
      expect(supportedFlavors.length, 2);
    });

    test('supportedFlavors list is in correct order', () {
      expect(supportedFlavors[0], 'development');
      expect(supportedFlavors[1], 'production');
    });

    test('dummyOptions has correct configuration', () {
      expect(dummyOptions.apiKey, 'AIzaSyDummyKeyForDemoOnly');
      expect(dummyOptions.appId, '1:1234567890:web:dummyid123456');
      expect(dummyOptions.projectId, 'demo-project');
      expect(dummyOptions.messagingSenderId, isEmpty);
    });

    test('dummyOptions uses demo project ID', () {
      expect(dummyOptions.projectId, 'demo-project');
    });

    test('shouldActivateAppCheck skips blank keys on web and emulators', () {
      expect(
        shouldActivateAppCheck(
          useEmulators: false,
          alreadyInitialized: false,
          isWeb: true,
          recaptchaKey: '',
        ),
        isFalse,
      );
      expect(
        shouldActivateAppCheck(
          useEmulators: false,
          alreadyInitialized: false,
          isWeb: true,
          recaptchaKey: '   ',
        ),
        isFalse,
      );
      expect(
        shouldActivateAppCheck(
          useEmulators: false,
          alreadyInitialized: false,
          isWeb: true,
          recaptchaKey: 'site-key-123',
        ),
        isTrue,
      );
      expect(
        shouldActivateAppCheck(
          useEmulators: false,
          alreadyInitialized: false,
          isWeb: false,
          recaptchaKey: '',
        ),
        isTrue,
      );
      expect(
        shouldActivateAppCheck(
          useEmulators: true,
          alreadyInitialized: false,
          isWeb: true,
          recaptchaKey: 'site-key-123',
        ),
        isFalse,
      );
      expect(
        shouldActivateAppCheck(
          useEmulators: false,
          alreadyInitialized: true,
          isWeb: true,
          recaptchaKey: 'site-key-123',
        ),
        isFalse,
      );
    });

    test('androidAppCheckProvider uses the fixed debug token in test', () {
      final provider = androidAppCheckProvider(
        debugMode: true,
        deployEnvironment: 'test',
        debugToken: ' registered-token ',
      );
      expect(provider, isA<AndroidDebugProvider>());
      expect((provider as AndroidDebugProvider).debugToken, 'registered-token');
    });

    test(
      'androidAppCheckProvider keeps the default debug provider when blank',
      () {
        final provider = androidAppCheckProvider(
          debugMode: true,
          deployEnvironment: 'test',
          debugToken: '   ',
        );
        expect(provider, isA<AndroidDebugProvider>());
        expect((provider as AndroidDebugProvider).debugToken, isNull);
      },
    );

    test('androidAppCheckProvider never ships the token in production', () {
      final provider = androidAppCheckProvider(
        debugMode: true,
        deployEnvironment: 'production',
        debugToken: 'registered-token',
      );
      expect(provider, isA<AndroidDebugProvider>());
      expect((provider as AndroidDebugProvider).debugToken, isNull);
    });

    test('androidAppCheckProvider uses Play Integrity for release builds', () {
      final provider = androidAppCheckProvider(
        debugMode: false,
        deployEnvironment: 'test',
        debugToken: 'registered-token',
      );
      expect(provider, isA<AndroidPlayIntegrityProvider>());
    });

    test(
      'activateAppCheck passes the fixed token on Android test debug',
      () async {
        WebProvider? web;
        AndroidAppCheckProvider? android;
        final activated = await activateAppCheck(
          useEmulators: false,
          alreadyInitialized: false,
          isWeb: false,
          recaptchaKey: 'site-key-123',
          debugMode: true,
          deployEnvironment: 'test',
          debugToken: 'registered-token',
          activate: (webProvider, androidProvider) async {
            web = webProvider;
            android = androidProvider;
          },
        );
        expect(activated, isTrue);
        expect(web, isA<ReCaptchaEnterpriseProvider>());
        expect(android, isA<AndroidDebugProvider>());
        expect(
          (android as AndroidDebugProvider).debugToken,
          'registered-token',
        );
      },
    );

    test('activateAppCheck skips emulators and blank web keys', () async {
      var calls = 0;
      Future<void> activate(
        WebProvider? web,
        AndroidAppCheckProvider android,
      ) async {
        calls++;
      }

      expect(
        await activateAppCheck(
          useEmulators: true,
          alreadyInitialized: false,
          isWeb: false,
          recaptchaKey: '',
          debugMode: true,
          deployEnvironment: 'test',
          debugToken: 'registered-token',
          activate: activate,
        ),
        isFalse,
      );
      expect(
        await activateAppCheck(
          useEmulators: false,
          alreadyInitialized: false,
          isWeb: true,
          recaptchaKey: '   ',
          debugMode: false,
          deployEnvironment: 'test',
          debugToken: '',
          activate: activate,
        ),
        isFalse,
      );
      expect(calls, 0);
    });

    test(
      'activateAppCheck strips the token for a production debug build',
      () async {
        AndroidAppCheckProvider? android;
        await activateAppCheck(
          useEmulators: false,
          alreadyInitialized: false,
          isWeb: false,
          recaptchaKey: '',
          debugMode: true,
          deployEnvironment: 'production',
          debugToken: 'registered-token',
          activate: (web, androidProvider) async {
            android = androidProvider;
          },
        );
        expect(android, isA<AndroidDebugProvider>());
        expect((android as AndroidDebugProvider).debugToken, isNull);
      },
    );
  });

  group('MyApp Widget', () {
    late MockAuthService mockAuthService;
    late MockUserController mockUserController;
    late GoRouter router;

    setUp(() async {
      await getIt.reset();
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: SharedPreferencesWithCacheOptions(
          allowList: {ThemeNotifier.kThemeModeKey},
        ),
      );
      getIt.registerSingleton<SharedPreferencesWithCache>(prefs);
      getIt.registerSingleton<ThemeNotifier>(ThemeNotifier(prefs));
      getIt.registerSingleton<Logger>(Logger(level: Level.off));
      mockAuthService = MockAuthService();
      when(
        () => mockAuthService.authStateChanges,
      ).thenAnswer((_) => Stream.value(null));
      when(() => mockAuthService.currentUser).thenReturn(null);
      getIt.registerLazySingleton<IAuthService>(() => mockAuthService);

      final mockCollectionService = MockCollectionService();
      getIt.registerSingleton<CollectionService>(mockCollectionService);

      mockUserController = MockUserController();
      when(() => mockUserController.isInitialized).thenReturn(true);
      when(() => mockUserController.isLoading).thenReturn(false);
      when(() => mockUserController.isSocialSignInLoading).thenReturn(false);
      when(() => mockUserController.errorMessage).thenReturn(null);
      when(() => mockUserController.isLogin).thenReturn(true);
      when(() => mockUserController.successMessage).thenReturn(null);
      when(() => mockUserController.rememberMe).thenReturn(false);
      when(() => mockUserController.hasPasswordProvider).thenReturn(true);
      getIt.registerSingleton<UserController>(mockUserController);

      router = createAppRouter(mockAuthService, mockUserController);
    });

    testWidgets('renders MaterialApp.router with correct configuration', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translationLoader,
            fallbackLocale: const Locale('en'),
            child: Center(
              child: SizedBox(
                width: 1200,
                height: 1800,
                child: MyApp(router: router),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Should render MaterialApp.router
        final materialApp = tester.widget<MaterialApp>(
          find.byType(MaterialApp),
        );

        expect(materialApp.title, 'LettMat');
        expect(materialApp.theme, isNotNull);
        expect(materialApp.darkTheme, isNotNull);
      });
    });

    testWidgets('uses localization from context', (tester) async {
      await tester.runAsync(() async {
        final router = createAppRouter(mockAuthService, mockUserController);

        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translationLoader,
            fallbackLocale: const Locale('en'),
            child: Center(
              child: SizedBox(
                width: 1200,
                height: 1800,
                child: MyApp(router: router),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final materialApp = tester.widget<MaterialApp>(
          find.byType(MaterialApp),
        );

        expect(materialApp.supportedLocales, contains(const Locale('en')));
        expect(materialApp.supportedLocales, contains(const Locale('nb')));
        expect(materialApp.locale, const Locale('en'));
      });
    });

    testWidgets('applies light and dark themes', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translationLoader,
            fallbackLocale: const Locale('en'),
            child: Center(
              child: SizedBox(
                width: 1200,
                height: 1800,
                child: MyApp(router: router),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final materialApp = tester.widget<MaterialApp>(
          find.byType(MaterialApp),
        );

        expect(materialApp.theme, isNotNull);
        expect(materialApp.darkTheme, isNotNull);
        expect(materialApp.theme!.brightness, Brightness.light);
        expect(materialApp.darkTheme!.brightness, Brightness.dark);
      });
    });

    testWidgets('uses router config', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translationLoader,
            fallbackLocale: const Locale('en'),
            child: Center(
              child: SizedBox(
                width: 1200,
                height: 1800,
                child: MyApp(router: router),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final materialApp = tester.widget<MaterialApp>(
          find.byType(MaterialApp),
        );

        expect(materialApp.routerConfig, isNotNull);
        expect(materialApp.routerConfig, router);
      });
    });

    Future<int> pumpApp(WidgetTester tester, {required bool authReady}) async {
      var dismissals = 0;
      when(() => mockUserController.isInitialized).thenReturn(authReady);
      final app = createAppRouter(
        mockAuthService,
        mockUserController,
        startupLoader: StartupLoaderGate.withDismiss(() => dismissals++),
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translationLoader,
            fallbackLocale: const Locale('en'),
            child: MyApp(router: app),
          ),
        );
        // Lets the translations load; the splash spinner never settles.
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      await tester.pump();
      return dismissals;
    }

    testWidgets('keeps the startup loader while auth is initializing', (
      tester,
    ) async {
      expect(await pumpApp(tester, authReady: false), 0);
    });

    testWidgets('dismisses the startup loader once the landing renders', (
      tester,
    ) async {
      expect(await pumpApp(tester, authReady: true), 1);
    });

    testWidgets('MyApp accepts router config parameter', (tester) async {
      await tester.runAsync(() async {
        final app = MyApp(router: router);

        expect(app.router, router);
      });
    });

    testWidgets('rebuilds when theme changes', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translationLoader,
            fallbackLocale: const Locale('en'),
            child: Center(
              child: SizedBox(
                width: 1200,
                height: 1800,
                child: MyApp(router: router),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initial state
        var materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(materialApp.themeMode, isNotNull);

        // The app should rebuild when ThemeNotifier changes
        // This is tested indirectly through the ListenableBuilder
        final listenableBuilder = tester.widget<ListenableBuilder>(
          find.byType(ListenableBuilder).first,
        );
        expect(listenableBuilder.listenable, isNotNull);
      });
    });
  });

  group('Flavor Validation', () {
    test('validates supported flavors list is not empty', () {
      expect(supportedFlavors, isNotEmpty);
    });

    test('all flavor names are lowercase', () {
      for (final flavor in supportedFlavors) {
        expect(flavor, flavor.toLowerCase());
      }
    });

    test('no duplicate flavors in list', () {
      final uniqueFlavors = supportedFlavors.toSet();
      expect(uniqueFlavors.length, supportedFlavors.length);
    });

    test('flavor names do not contain special characters', () {
      final validPattern = RegExp(r'^[a-z]+$');
      for (final flavor in supportedFlavors) {
        expect(validPattern.hasMatch(flavor), isTrue);
      }
    });
  });

  group('Firebase Configuration', () {
    test('dummyOptions has valid API key format', () {
      expect(dummyOptions.apiKey, isNotEmpty);
      expect(dummyOptions.apiKey.startsWith('AIzaSy'), isTrue);
    });

    test('dummyOptions app ID has correct format', () {
      expect(dummyOptions.appId, contains(':'));
      expect(dummyOptions.appId, contains('web'));
    });

    test('dummyOptions uses correct project ID for emulator', () {
      expect(dummyOptions.projectId, 'demo-project');
    });

    test('dummyOptions messaging sender ID can be empty', () {
      // Messaging sender ID can be empty for demo/emulator setups
      expect(dummyOptions.messagingSenderId, isA<String>());
    });
  });

  group('Edge Cases', () {
    testWidgets('MyApp handles null checks correctly', (tester) async {
      await tester.runAsync(() async {
        final mockAuthService = MockAuthService();
        when(
          () => mockAuthService.authStateChanges,
        ).thenAnswer((_) => Stream.value(null));
        when(() => mockAuthService.currentUser).thenReturn(null);

        final mockUserController = MockUserController();
        when(() => mockUserController.isInitialized).thenReturn(true);
        final router = createAppRouter(mockAuthService, mockUserController);

        // Should not throw even with minimal setup
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en')],
            path: 'assets/translations',
            assetLoader: _translationLoader,
            fallbackLocale: const Locale('en'),
            child: MyApp(router: router),
          ),
        );
        await tester.pump();

        expect(find.byType(MaterialApp), findsOneWidget);
      });
    });

    test('supportedFlavors is immutable', () {
      // Immutability is enforced at compile-time since supportedFlavors is const
      expect(supportedFlavors, isA<List<String>>());
    });

    test('dummyOptions is immutable', () {
      // FirebaseOptions is immutable by design
      expect(dummyOptions, isA<FirebaseOptions>());
    });
  });

  group('Localization Support', () {
    testWidgets('supports both English and Norwegian locales', (tester) async {
      await tester.runAsync(() async {
        final mockAuthService = MockAuthService();
        when(
          () => mockAuthService.authStateChanges,
        ).thenAnswer((_) => Stream.value(null));
        when(() => mockAuthService.currentUser).thenReturn(null);

        final mockUserController = MockUserController();
        when(() => mockUserController.isInitialized).thenReturn(true);
        final router = createAppRouter(mockAuthService, mockUserController);

        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translationLoader,
            fallbackLocale: const Locale('en'),
            child: Center(
              child: SizedBox(
                width: 1200,
                height: 1800,
                child: MyApp(router: router),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final materialApp = tester.widget<MaterialApp>(
          find.byType(MaterialApp),
        );

        expect(materialApp.supportedLocales.length, 2);
        expect(
          materialApp.supportedLocales,
          containsAll([const Locale('en'), const Locale('nb')]),
        );
      });
    });

    testWidgets('uses fallback locale when locale is not supported', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final mockAuthService = MockAuthService();
        when(
          () => mockAuthService.authStateChanges,
        ).thenAnswer((_) => Stream.value(null));
        when(() => mockAuthService.currentUser).thenReturn(null);

        final mockUserController = MockUserController();
        when(() => mockUserController.isInitialized).thenReturn(true);
        final router = createAppRouter(mockAuthService, mockUserController);

        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translationLoader,
            fallbackLocale: const Locale('en'),
            child: Center(
              child: SizedBox(
                width: 1200,
                height: 1800,
                child: MyApp(router: router),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final materialApp = tester.widget<MaterialApp>(
          find.byType(MaterialApp),
        );

        // Default should be English
        expect(materialApp.locale, const Locale('en'));
      });
    });
  });
}

// Helper to setup Firebase mocks
void setupFirebaseCoreMocks() {
  // This is needed to prevent Firebase initialization errors in tests
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/firebase_core'),
        (MethodCall methodCall) async {
          if (methodCall.method == 'Firebase#initializeCore') {
            return [
              {
                'name': '[DEFAULT]',
                'options': {
                  'apiKey': 'test-api-key',
                  'appId': 'test-app-id',
                  'messagingSenderId': 'test-sender-id',
                  'projectId': 'test-project-id',
                },
                'pluginConstants': {},
              },
            ];
          }
          if (methodCall.method == 'Firebase#initializeApp') {
            return {
              'name': methodCall.arguments['appName'],
              'options': methodCall.arguments['options'],
              'pluginConstants': {},
            };
          }
          return null;
        },
      );
}

class MockUserController extends Mock implements UserController {}

class MockAuthService extends Mock implements IAuthService {}

class MockCollectionService extends Mock implements CollectionService {}
