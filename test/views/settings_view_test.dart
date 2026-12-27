import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:foodsavr/contracts/domain_lifecycle.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/features/third_party_integration/services/oauth_service.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/constants/public_routes.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/app/routes.dart';
import 'package:foodsavr/widgets/common/app_breadcrumbs.dart';
import 'package:foodsavr/views/legal_document_view.dart';
import 'package:foodsavr/views/changelog_view.dart';
import 'package:go_router/go_router.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/controllers/pwa_install_controller.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/widgets/settings/about_section.dart';
import 'package:foodsavr/widgets/settings/appearance_section.dart';
import 'package:foodsavr/widgets/settings/domain_lifecycle_section.dart';
import 'package:foodsavr/widgets/settings/functionality_section.dart';
import 'package:foodsavr/widgets/settings/settings_section.dart';
import 'package:foodsavr/widgets/settings/shorthand_toggles.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:foodsavr/views/settings_view.dart';
import 'package:foodsavr/widgets/settings/settings_section_id.dart';
import 'package:foodsavr/widgets/settings/settings_task_bar.dart';
import 'package:logger/logger.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../helpers/test_translation_loader.dart';
import '../support/app_flows.dart';

final _translations = MultiLocaleTestTranslationLoader();

class _MockUser extends Mock implements User {}

class _MockSecureStorage extends Mock implements SecureStorage {}

class _MockAuthService extends Mock implements IAuthService {}

class _MockAuthController extends Mock
    with ChangeNotifier
    implements UserController {}

class _MockCollectionService extends Mock implements CollectionService {}

class _MockProductService extends Mock implements ProductService {}

class _MockGroceryStoreAuthService extends Mock implements IOAuthService {}

class _FakeSettingsPwaBridge implements PwaBridge {
  _FakeSettingsPwaBridge({required this.isInstalled});

  @override
  bool get isSupported => true;

  @override
  final bool isInstalled;

  @override
  bool get canPrompt => false;

  @override
  PwaPlatformHint get platformHint => PwaPlatformHint.standard;

  @override
  Stream<void> get onStateChanged => const Stream.empty();

  @override
  Future<PwaPromptResult> promptInstall() async => PwaPromptResult.unavailable;

  @override
  void dispose() {}
}

class _TestWrapper extends StatelessWidget {
  final Widget child;

  const _TestWrapper({required this.child});

  static Widget withRouter(BuildContext context, GoRouter router) {
    return MaterialApp.router(
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      routerConfig: router,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      home: Center(child: SizedBox(width: 1200, height: 2800, child: child)),
    );
  }
}

void main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];

  setUpAll(() {
    registerFallbackValue(Provider.coop);
    // Increase surface size to avoid overflows in tests
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.physicalSize = const Size(
      1200,
      2800,
    );
    binding.platformDispatcher.views.first.devicePixelRatio = 1.0;
  });

  tearDownAll(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.resetPhysicalSize();
    binding.platformDispatcher.views.first.resetDevicePixelRatio();
  });

  group('SettingsView Widget Tests', () {
    late _MockAuthService mockAuthService;
    late _MockCollectionService mockCollectionService;
    late InMemoryPreferencesRepository preferencesRepository;
    late PreferencesController preferencesController;
    late CollectionPreferencesController collectionPreferencesController;

    setUp(() async {
      PackageInfo.setMockInitialValues(
        appName: 'foodsavr',
        packageName: 'app.foodsavr',
        version: '2.3.4',
        buildNumber: '56',
        buildSignature: '',
      );
      await getIt.reset();
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({});
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: SharedPreferencesWithCacheOptions(
          allowList: {ThemeNotifier.kThemeModeKey},
        ),
      );
      getIt.registerSingleton<SharedPreferencesWithCache>(prefs);
      getIt.registerSingleton<ThemeNotifier>(ThemeNotifier(prefs));
      getIt.registerSingleton<Logger>(Logger(level: Level.off));

      mockAuthService = _MockAuthService();
      when(
        () => mockAuthService.authStateChanges,
      ).thenAnswer((_) => const Stream.empty());
      when(() => mockAuthService.currentUser).thenReturn(null);
      getIt.registerLazySingleton<IAuthService>(() => mockAuthService);

      mockCollectionService = _MockCollectionService();
      when(
        () => mockCollectionService.getCollectionsForUser(
          'user-1',
          type: CollectionType.inventory,
        ),
      ).thenAnswer(
        (_) async => const [
          Collection(
            id: 'inv-1',
            name: 'Fridge',
            productIds: [],
            userId: 'user-1',
          ),
          Collection(
            id: 'inv-2',
            name: 'Pantry',
            productIds: [],
            userId: 'user-1',
          ),
        ],
      );
      when(
        () => mockCollectionService.getCollectionsForUser('user-1'),
      ).thenAnswer((_) async => []);
      getIt.registerSingleton<CollectionService>(mockCollectionService);
      getIt.registerSingleton<ProductService>(_MockProductService());
      when(() => mockAuthService.getUserId()).thenReturn('user-1');
      preferencesRepository = InMemoryPreferencesRepository();
      preferencesController = PreferencesController(
        mockAuthService,
        preferencesRepository,
        getIt<Logger>(),
      );
      getIt.registerSingleton<PreferencesController>(preferencesController);
      collectionPreferencesController = CollectionPreferencesController(
        preferencesController,
        mockCollectionService,
        getIt<Logger>(),
      );
      getIt.registerSingleton<CollectionPreferencesController>(
        collectionPreferencesController,
      );
      getIt.registerSingleton<FeatureModuleResolver>(
        bundledResolver(preferencesController),
      );
      final mockAuthController = _MockAuthController();
      when(() => mockAuthController.isLoading).thenReturn(false);
      when(() => mockAuthController.errorMessage).thenReturn(null);
      when(() => mockAuthController.isLogin).thenReturn(true);
      when(() => mockAuthController.successMessage).thenReturn(null);
      when(() => mockAuthController.rememberMe).thenReturn(false);
      when(() => mockAuthController.displayName).thenReturn('Test User');
      when(() => mockAuthController.email).thenReturn('test@test.com');
      when(() => mockAuthController.photoUrl).thenReturn(null);
      when(() => mockAuthController.isAnonymous).thenReturn(false);
      when(() => mockAuthController.user).thenReturn(null);
      getIt.registerSingleton<UserController>(mockAuthController);

      final groceryStoreAuthService = _MockGroceryStoreAuthService();
      final connections = {
        Provider.coop: const Connection(sourceId: 'coop'),
        Provider.rema: const Connection(sourceId: 'rema'),
        Provider.trumf: Connection(
          sourceId: 'trumf',
          accessToken: 'token',
          refreshToken: 'token',
          idToken: 'token',
          accessTokenExpiration: DateTime.now().add(const Duration(hours: 1)),
        ),
      };
      when(() => groceryStoreAuthService.getConnection(any())).thenAnswer(
        (invocation) async =>
            connections[invocation.positionalArguments.single as Provider],
      );
      for (final MapEntry(key: provider, value: connection)
          in connections.entries) {
        switch (provider) {
          case Provider.coop:
            expect(connection.isAvailable, true);
            expect(connection.isConnected, false);
            break;
          case Provider.rema:
            expect(connection.isAvailable, true);
            expect(connection.isConnected, false);
            expect(connection.status, Status.not_configured);
            break;
          case Provider.trumf:
            expect(connection.isAvailable, true);
            expect(connection.isConnected, true);
            break;
        }
      }
      when(
        () => groceryStoreAuthService.authorize(any()),
      ).thenAnswer((_) async {});
      when(
        () => groceryStoreAuthService.fetchUserProfile(any()),
      ).thenAnswer((_) async => null);
      getIt.registerLazySingleton<IOAuthService>(() => groceryStoreAuthService);
      getIt.registerSingleton<OAuthController>(
        OAuthController(groceryStoreAuthService, getIt<Logger>()),
      );
      registerAppFlows();
    });

    testWidgets('settings renders at web width without a native WebView', (
      tester,
    ) async {
      await getIt.unregister<OAuthController>();
      final storage = _MockSecureStorage();
      when(() => storage.accountGeneration).thenReturn(0);
      getIt.registerLazySingleton<OAuthController>(
        () => OAuthController(
          OAuthService(getIt<Logger>(), storage),
          getIt<Logger>(),
        ),
      );

      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Settings'), findsOneWidget);
        expect(find.text('BEHAVIOR'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('renders all settings sections', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();

        for (final label in [
          'Profile',
          'Functionality',
          'Import and export',
          'Social connections',
          'Appearance',
          'About',
        ]) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        for (final splitLabel in [
          'Language',
          'Theme Mode',
          "What's new",
          'Legal',
        ]) {
          expect(find.text(splitLabel), findsNothing, reason: splitLabel);
        }
        // Non-admins must not see the Catalog review section (no blank pane).
        expect(find.text('Catalog'), findsNothing);
        expect(find.text('BEHAVIOR'), findsOneWidget);
        expect(find.text('FEATURES'), findsOneWidget);
        expect(find.text('Barcode scanning'), findsOneWidget);
        expect(find.text('PERMISSIONS'), findsOneWidget);
        expect(find.text('Camera access'), findsOneWidget);
        expect(find.text('GROCERY INTEGRATIONS'), findsOneWidget);
        expect(find.text('Coop Medlem'), findsOneWidget);
        expect(find.text('Rema'), findsOneWidget);
        expect(find.text('Trumf'), findsOneWidget);
        expect(find.textContaining('Two-factor'), findsNothing);
        // expect(find.byType(VectorGraphic), findsNWidgets(3));
        // expect(find.text('Not connected'), findsNothing);
      });
    });

    testWidgets('the language pill changes the language at once', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: Builder(
              builder: (context) => MaterialApp(
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                home: const SettingsView(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Appearance'));
        await tester.pumpAndSettle();
        expect(find.byType(LanguageTogglePill), findsOneWidget);
        expect(find.text('English'), findsOneWidget);

        await tester.tap(find.text('NO'));
        await tester.pumpAndSettle();

        // No selector opens; the hub and the open section follow.
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(Dialog), findsNothing);
        expect(find.text('Funksjonalitet'), findsOneWidget);
        expect(find.text('UTSEENDE'), findsOneWidget);
        expect(find.text('Norsk'), findsOneWidget);

        await tester.tap(find.text('EN'));
        await tester.pumpAndSettle();
        expect(find.text('Functionality'), findsOneWidget);
      });
    });

    testWidgets('the theme pill changes the theme at once', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Appearance'));
        await tester.pumpAndSettle();
        expect(find.byType(ThemeTogglePill), findsOneWidget);
        expect(find.text('System'), findsWidgets);

        await tester.tap(find.byIcon(Icons.dark_mode));
        await tester.pumpAndSettle();

        expect(getIt<ThemeNotifier>().themeMode, ThemeMode.dark);
        expect(find.text('Dark'), findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);
      });
    });

    testWidgets('wide windows show the section beside the hub', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();

        final section = tester.getRect(find.byType(SettingsSection).first);
        final hub = tester.getCenter(find.text('Profile'));
        expect(section.width, SettingsSection.maxContentWidth - 32);
        expect(section.left, greaterThan(hub.dx));
      });
    });

    for (final locale in const [Locale('en'), Locale('nb')]) {
      testWidgets('fills a narrow window without overflow in $locale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(360, 3200);
        addTearDown(() => tester.view.physicalSize = const Size(1200, 2800));
        final user = _MockUser();
        when(() => user.displayName).thenReturn('Kari Nordmann');
        when(
          () => user.email,
        ).thenReturn('kari.nordmann.lang.adresse@example.com');
        when(() => user.isAnonymous).thenReturn(false);
        when(() => user.photoURL).thenReturn(null);
        when(() => user.providerData).thenReturn(const []);
        when(() => mockAuthService.currentUser).thenReturn(user);

        await tester.runAsync(() async {
          await tester.pumpWidget(
            EasyLocalization(
              supportedLocales: const [Locale('en'), Locale('nb')],
              path: 'assets/translations',
              assetLoader: _translations,
              fallbackLocale: const Locale('en'),
              startLocale: locale,
              child: Builder(
                builder: (context) => MaterialApp(
                  localizationsDelegates: context.localizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                  home: const SettingsView(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final account = getIt<UserController>() as _MockAuthController;
          when(() => account.displayName).thenReturn('Kari Nordmann');
          when(
            () => account.email,
          ).thenReturn('kari.nordmann.lang.adresse@example.com');

          final functionality = locale.languageCode == 'nb'
              ? 'Funksjonalitet'
              : 'Functionality';
          final profile = locale.languageCode == 'nb' ? 'Profil' : 'Profile';
          await tester.tap(find.text(functionality));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            tester.getSize(find.byType(SettingsSection).first).width,
            360 - 32,
          );

          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          await tester.tap(find.text(profile));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.text('kari.nordmann.lang.adresse@example.com'),
            findsOneWidget,
          );
        });
      });
    }

    testWidgets('settings links open the public legal modal routes', (
      tester,
    ) async {
      final router = GoRouter(
        initialLocation: '/settings/about',
        routes: [
          GoRoute(
            path: '/settings',
            builder: (_, _) => const SettingsView(),
            routes: [
              GoRoute(
                path: 'about',
                builder: (_, _) =>
                    const SettingsView(section: SettingsSectionId.about),
              ),
            ],
          ),
          GoRoute(path: PublicRoutes.terms, pageBuilder: termsPage),
          GoRoute(path: PublicRoutes.privacy, pageBuilder: privacyPage),
          GoRoute(path: PublicRoutes.changelog, pageBuilder: changelogPage),
        ],
      );
      addTearDown(router.dispose);

      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: Builder(
              builder: (context) => _TestWrapper.withRouter(context, router),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final (label, title) in [
          ('Terms of Service', 'Terms of Service'),
          ('Privacy Notice', 'Privacy Notice'),
        ]) {
          await tester.tap(find.text(label));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.widgetWithText(LegalDocumentView, title), findsOneWidget);
          expect(find.byType(Dialog), findsOneWidget);
          router.pop();
          await tester.pumpAndSettle();
        }
        await tester.tap(
          find.descendant(
            of: find.byType(AboutSection),
            matching: find.text("What's new"),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(ChangelogView), findsOneWidget);
        expect(
          find.textContaining('November 28, 2026', findRichText: true),
          findsOneWidget,
        );
        router.pop();
        await tester.pumpAndSettle();
      });
    });

    testWidgets('profile is a sub-section and holds the account actions', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Delete Account'), findsNothing);
        await tester.tap(find.text('Profile'));
        await tester.pumpAndSettle();

        expect(find.text('Delete Account'), findsOneWidget);
        expect(find.text('Log Out'), findsOneWidget);
        expect(find.byType(CircleAvatar), findsOneWidget);
        expect(find.text('CONNECTIONS'), findsNothing);
        expect(find.textContaining('Two-factor'), findsNothing);
      });
    });

    testWidgets('displays app version correctly', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('About'));
        await tester.pumpAndSettle();

        expect(find.text('App Version'), findsOneWidget);
        expect(find.text('2.3.4 (56)'), findsOneWidget);
      });
    });

    testWidgets('app version tile is not tappable', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('About'));
        await tester.pumpAndSettle();

        expect(find.text('App Version'), findsOneWidget);

        // Tapping it should do nothing (no modal/dialog should appear)
        await tester.tap(find.text('App Version'));
        await tester.pumpAndSettle();

        // No dialog or bottom sheet should appear
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
      });
    });

    testWidgets('all settings icons are displayed', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.palette_outlined), findsOneWidget);
        expect(find.byIcon(Icons.info_outline), findsOneWidget);
        await tester.tap(find.text('Appearance'));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.dark_mode_outlined), findsOneWidget);
        expect(find.byIcon(Icons.language_outlined), findsOneWidget);
        await tester.tap(find.text('About'));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.description_outlined), findsOneWidget);
        expect(find.byIcon(Icons.privacy_tip_outlined), findsOneWidget);
        expect(find.byIcon(Icons.new_releases_outlined), findsOneWidget);
      });
    });

    testWidgets('shows Install App tile on web when not yet installed', (
      tester,
    ) async {
      final pwaController = PwaInstallController(
        bridge: _FakeSettingsPwaBridge(isInstalled: false),
      );
      addTearDown(pwaController.dispose);
      getIt.registerSingleton<PwaInstallController>(pwaController);

      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('About'));
        await tester.pumpAndSettle();

        expect(find.text('Install App'), findsOneWidget);
        expect(
          find.text('Add FoodSavr to your home screen or desktop'),
          findsOneWidget,
        );
      });
    });

    testWidgets('shows App Installed tile on web when installed', (
      tester,
    ) async {
      final pwaController = PwaInstallController(
        bridge: _FakeSettingsPwaBridge(isInstalled: true),
      );
      addTearDown(pwaController.dispose);
      getIt.registerSingleton<PwaInstallController>(pwaController);

      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('About'));
        await tester.pumpAndSettle();

        expect(find.text('App Installed'), findsOneWidget);
      });
    });

    testWidgets('behavior section shows defaults and saves a new window', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('BEHAVIOR'), findsOneWidget);
        expect(find.text('6 days'), findsOneWidget);
        expect(find.text('First inventory'), findsOneWidget);

        await tester.tap(find.text('Expiring soon window'));
        await tester.pumpAndSettle();
        expect(find.text('Save'), findsNothing);
        expect(find.text('Cancel'), findsNothing);
        // Each step applies at once, without a save confirmation.
        await tester.tap(find.byIcon(Icons.remove));
        await tester.pumpAndSettle();

        expect(collectionPreferencesController.expiringSoonDays, 5);
        expect(preferencesRepository.saved.last.$2.expiringSoonDays, 5);

        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('5 days'), findsOneWidget);
      });
    });

    testWidgets('behavior section chooses and clears the default inventory', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Default inventory'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pantry'));
        await tester.pumpAndSettle();

        expect(collectionPreferencesController.defaultInventoryId, 'inv-2');
        expect(find.text('Pantry'), findsOneWidget);

        await tester.tap(find.text('Default inventory'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('First inventory'));
        await tester.pumpAndSettle();

        expect(collectionPreferencesController.defaultInventoryId, isNull);
        expect(find.text('First inventory'), findsOneWidget);
      });
    });

    testWidgets('behavior section is translated', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            startLocale: const Locale('nb'),
            child: const _TestWrapper(child: SettingsView()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('ATFERD'), findsOneWidget);
        expect(find.text('Standardlager'), findsOneWidget);
      });
    });

    testWidgets('the task bar switches language and signs out', (tester) async {
      var signedOut = false;
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: _TestWrapper(
              child: SettingsTaskBar(
                themeNotifier: getIt<ThemeNotifier>(),
                onSignOut: (_) => signedOut = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('EN'), findsOneWidget);
        final semantics = tester.ensureSemantics();
        var language = tester.getSemantics(find.byTooltip('Switch language'));
        while (language.tooltip.isEmpty &&
            language.label.isEmpty &&
            language.parent != null) {
          language = language.parent!;
        }
        final name = language.tooltip.isEmpty
            ? language.label
            : language.tooltip;
        final childLabels = <String>[];
        language.visitChildren((child) {
          childLabels.add(child.label);
          return true;
        });
        expect(name, 'Switch language');
        expect(childLabels.join(' '), isNot(contains('EN')));
        semantics.dispose();
        await tester.tap(find.byTooltip('Switch language'));
        await tester.pumpAndSettle();
        expect(find.text('NO'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.logout));
        await tester.pumpAndSettle();
        expect(signedOut, isTrue);
      });
    });

    testWidgets(
      'shows Catalog section for admins and never lists Grocery integrations',
      (tester) async {
        final catalog = FakeCatalogApi()..canReview = true;
        if (getIt.isRegistered<CatalogApi>()) {
          await getIt.unregister<CatalogApi>();
        }
        getIt.registerSingleton<CatalogApi>(catalog);
        final modules = FeatureModuleRegistry.parse(
          File(featureModuleCatalogAsset).readAsStringSync(),
        );
        await tester.runAsync(() async {
          await tester.pumpWidget(
            EasyLocalization(
              supportedLocales: const [Locale('en'), Locale('nb')],
              path: 'assets/translations',
              assetLoader: _translations,
              fallbackLocale: const Locale('en'),
              child: FeatureModuleScope(
                modules: modules,
                child: const _TestWrapper(child: SettingsView()),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Catalog'), findsOneWidget);
          expect(find.text('Grocery integrations'), findsNothing);
          expect(find.text('GROCERY INTEGRATIONS'), findsOneWidget);
        });
      },
    );

    testWidgets(
      'hides store connections in Functionality when loyaltyCards and storePurchaseSync are both off',
      (tester) async {
        final modules = FeatureModuleRegistry.parse(
          File(featureModuleCatalogAsset).readAsStringSync(),
          remoteEnabled: (key) => key != 'module_loyalty_cards',
        );
        await tester.runAsync(() async {
          await tester.pumpWidget(
            EasyLocalization(
              supportedLocales: const [Locale('en'), Locale('nb')],
              path: 'assets/translations',
              assetLoader: _translations,
              fallbackLocale: const Locale('en'),
              child: FeatureModuleScope(
                modules: modules,
                child: const _TestWrapper(child: SettingsView()),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('GROCERY INTEGRATIONS'), findsNothing);
        });
      },
    );

    testWidgets(
      'on Web, Functionality hides store connections when storePurchaseSync is off even if loyaltyCards is on',
      (tester) async {
        final modules = FeatureModuleRegistry.parse(
          File(featureModuleCatalogAsset).readAsStringSync(),
          remoteEnabled: (key) => key != 'module_store_purchase_sync',
        );
        await tester.runAsync(() async {
          await tester.pumpWidget(
            EasyLocalization(
              supportedLocales: const [Locale('en'), Locale('nb')],
              path: 'assets/translations',
              assetLoader: _translations,
              fallbackLocale: const Locale('en'),
              child: FeatureModuleScope(
                modules: modules,
                child: _TestWrapper(
                  child: Scaffold(
                    body: SingleChildScrollView(
                      child: FunctionalitySection(
                        camera: getIt<CameraPreferenceService>(),
                        logger: getIt<Logger>(),
                        collections: mockCollectionService,
                        auth: mockAuthService,
                        connections: getIt<OAuthController>(),
                        isWebOverride: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('GROCERY INTEGRATIONS'), findsNothing);
        });
      },
    );

    testWidgets('hides DomainLifecycleSection in production builds', (
      tester,
    ) async {
      final lifecycle = _MockDomainLifecycle();
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: _TestWrapper(
              child: Scaffold(
                body: SingleChildScrollView(
                  child: FunctionalitySection(
                    camera: getIt<CameraPreferenceService>(),
                    logger: getIt<Logger>(),
                    collections: mockCollectionService,
                    auth: mockAuthService,
                    lifecycle: lifecycle,
                    isProduction: true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(DomainLifecycleSection), findsNothing);
      });
    });

    testWidgets(
      'medium viewports hide the AppBar BackButton when breadcrumbs handle back',
      (tester) async {
        await tester.runAsync(() async {
          await tester.pumpWidget(
            EasyLocalization(
              supportedLocales: const [Locale('en'), Locale('nb')],
              path: 'assets/translations',
              assetLoader: _translations,
              fallbackLocale: const Locale('en'),
              child: Builder(
                builder: (context) => MaterialApp(
                  localizationsDelegates: context.localizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                  home: Center(
                    child: SizedBox(
                      width: 700,
                      height: 900,
                      child: AppBreadcrumbs(
                        pathOverride: '/settings/profile',
                        child: const SettingsView(
                          section: SettingsSectionId.profile,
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

        expect(find.bySemanticsLabel('Back to Settings'), findsOneWidget);
        expect(find.byType(BackButton), findsNothing);
      },
    );

    testWidgets('split /settings resolves to the functionality section', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final router = GoRouter(
        initialLocation: '/settings',
        routes: [
          GoRoute(
            path: '/settings',
            redirect: settingsRootRedirect,
            builder: (_, _) => const Text('settings root'),
            routes: [
              GoRoute(
                path: SettingsSectionId.functionality.path,
                builder: (_, _) => const Text('functionality pane'),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      expect(
        router.routeInformationProvider.value.uri.path,
        '/settings/functionality',
      );
      expect(find.text('functionality pane'), findsOneWidget);
    });

    testWidgets('legacy settings sub-routes redirect to appearance and about', (
      tester,
    ) async {
      final router = GoRouter(
        initialLocation: '/settings/language',
        routes: shellBranches[4].routes,
      );
      addTearDown(router.dispose);

      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('nb')],
            path: 'assets/translations',
            assetLoader: _translations,
            fallbackLocale: const Locale('en'),
            child: Builder(
              builder: (context) => _TestWrapper.withRouter(context, router),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          router.routeInformationProvider.value.uri.path,
          '/settings/appearance',
        );
        expect(find.byType(AppearanceSection), findsOneWidget);

        router.go('/settings/theme');
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          '/settings/appearance',
        );
        expect(find.byType(AppearanceSection), findsOneWidget);

        for (final legacy in ['/settings/changelog', '/settings/legal']) {
          router.go(legacy);
          await tester.pumpAndSettle();
          expect(
            router.routeInformationProvider.value.uri.path,
            '/settings/about',
            reason: legacy,
          );
          expect(find.byType(AboutSection), findsOneWidget);
        }
      });
    });
  });
}

class _MockDomainLifecycle extends Mock implements DomainLifecycle {}
