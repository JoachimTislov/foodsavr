import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/loyalty_cards_controller.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_card_store.dart';
import 'package:foodsavr/features/loyalty_cards/widgets/ean13_barcode_widget.dart';
import 'package:foodsavr/features/loyalty_cards/widgets/qr_code_widget.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/screen_wake_lock.dart';
import 'package:foodsavr/services/screen_wake_lock_stub.dart';
import 'package:foodsavr/views/loyalty_cards_view.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../helpers/test_translation_loader.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _FakeBffClient implements IIntegrationBffClient {
  @override
  bool isConfigured = false;

  @override
  Uri? get baseUri =>
      isConfigured ? Uri.parse('https://bff.example.com') : null;

  List<BffConnectionStatus> connections = const [];
  CapabilitiesSnapshot? capabilities;
  Future<LoyaltyCodePayload> Function(String sourceId, LoyaltyCodeMode? mode)?
  onFetchLoyaltyCode;

  @override
  Future<List<BffConnectionStatus>> listConnections() async => connections;

  @override
  Future<CapabilitiesSnapshot> fetchCapabilities() async =>
      capabilities ?? CapabilitiesSnapshot.empty(DateTime.utc(2026));

  @override
  Future<LoyaltyCodePayload> fetchLoyaltyCode(
    String sourceId, {
    LoyaltyCodeMode? mode,
  }) async {
    if (onFetchLoyaltyCode != null) {
      return onFetchLoyaltyCode!(sourceId, mode);
    }
    throw const SourceException(SourceErrorKind.unavailable, 'Offline');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWakeLock implements ScreenWakeLock {
  int acquireCount = 0;
  int releaseCount = 0;

  @override
  Future<void> acquire() async {
    acquireCount++;
  }

  @override
  Future<void> release() async {
    releaseCount++;
  }
}

void main() {
  late TestTranslationLoader translationLoader;
  late _MockAuthService authService;
  late InMemoryLocalKeyValueStore localStore;
  late LoyaltyCardStore cardStore;
  late _FakeBffClient bffClient;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    translationLoader = TestTranslationLoader();
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    EasyLocalization.logger.enableLevels = [];
    await EasyLocalization.ensureInitialized();
  });

  setUp(() {
    authService = _MockAuthService();
    when(() => authService.getUserId()).thenReturn('test-owner');
    when(() => authService.currentUser).thenReturn(null);
    when(
      () => authService.authStateChanges,
    ).thenAnswer((_) => const Stream<User?>.empty());

    localStore = InMemoryLocalKeyValueStore();
    cardStore = LoyaltyCardStore(localStore);
    bffClient = _FakeBffClient();
  });

  LoyaltyCardsController buildController() => LoyaltyCardsController(
    authService,
    cardStore,
    bffClient,
    const IntegrationAvailabilityEvaluator(),
    SourceAdapterRegistry(const []),
    Logger(level: Level.off),
  );

  Future<void> pumpCardsView(
    WidgetTester tester, {
    required LoyaltyCardsController controller,
    ScreenWakeLock? wakeLock,
    Future<bool> Function(Uri)? openUrl,
    ThemeMode themeMode = ThemeMode.light,
  }) async {
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: translationLoader,
        fallbackLocale: const Locale('en'),
        startLocale: const Locale('en'),
        saveLocale: false,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: ThemeData.light(useMaterial3: true),
            darkTheme: ThemeData.dark(useMaterial3: true),
            themeMode: themeMode,
            home: LoyaltyCardsView(
              controller: controller,
              wakeLock: wakeLock,
              openUrl: openUrl,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('LoyaltyCardsView', () {
    testWidgets(
      'shows empty state without manual barcode entry and keeps a cached store barcode on a pure white surface',
      (tester) async {
        final controller = buildController();
        addTearDown(controller.dispose);
        final wakeLock = _FakeWakeLock();

        await pumpCardsView(
          tester,
          controller: controller,
          wakeLock: wakeLock,
          themeMode: ThemeMode.dark,
        );

        expect(find.text('No loyalty cards yet'), findsOneWidget);
        expect(find.text('Add barcode manually'), findsNothing);
        expect(
          find.byKey(const Key('empty_add_manual_card_button')),
          findsNothing,
        );
        expect(find.byKey(const Key('loyalty_cards_add_button')), findsNothing);
        expect(find.text('Connect a store'), findsOneWidget);

        bffClient.isConfigured = true;
        bffClient.connections = const [
          BffConnectionStatus(
            sourceId: 'rema',
            state: BffConnectionState.connected,
            capabilities: {SourceCapability.loyaltyCode},
          ),
        ];
        await cardStore.cacheStaticCode(
          'test-owner',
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
        bffClient.onFetchLoyaltyCode = (sourceId, mode) async {
          return const LoyaltyCodePayload(
            sourceId: 'rema',
            chainName: 'Rema 1000',
            format: LoyaltyCodeFormat.ean13,
            value: '4006381333931',
            mode: LoyaltyCodeMode.staticOffline,
          );
        };
        await controller.load();
        await tester.pumpAndSettle();

        expect(find.byType(Ean13BarcodeWidget), findsOneWidget);
        expect(find.byKey(const Key('edit_manual_card_button')), findsNothing);

        final cardWidget = tester.widget<Card>(
          find.byKey(const Key('loyalty_scanner_surface')),
        );
        expect(cardWidget.color, Colors.white);
      },
    );

    testWidgets(
      'renders rotating QR countdown, manual refresh, wallet pass link, and offline retry',
      (tester) async {
        bffClient.isConfigured = true;
        bffClient.connections = const [
          BffConnectionStatus(
            sourceId: 'rema',
            state: BffConnectionState.connected,
            capabilities: {SourceCapability.loyaltyCode},
          ),
        ];

        var fetchCount = 0;
        var shouldFail = false;
        bffClient.onFetchLoyaltyCode = (sourceId, mode) async {
          if (shouldFail) {
            throw const SourceException(
              SourceErrorKind.unavailable,
              'Connection lost',
            );
          }
          fetchCount++;
          return LoyaltyCodePayload(
            sourceId: sourceId,
            chainName: 'Rema 1000',
            format: LoyaltyCodeFormat.qr,
            value: 'ROTATING-QR-$fetchCount',
            mode: mode ?? LoyaltyCodeMode.bonusId,
            expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 45)),
            ttlSeconds: 45,
            refreshable: true,
            walletPasses: const [
              WalletPassLink(
                platform: WalletPassPlatform.googleWallet,
                url: 'https://pay.google.com/gp/v/save/test-pass',
                label: 'Add to Google Wallet',
              ),
            ],
          );
        };

        final openedUris = <Uri>[];
        final controller = buildController();
        addTearDown(controller.dispose);

        await pumpCardsView(
          tester,
          controller: controller,
          wakeLock: _FakeWakeLock(),
          openUrl: (uri) async {
            openedUris.add(uri);
            return true;
          },
        );

        expect(find.byType(QrCodeWidget), findsOneWidget);
        expect(find.textContaining('Refreshes in'), findsOneWidget);

        // Tap Google Wallet pass button.
        final walletButton = find.byKey(
          const Key('wallet_pass_button_googleWallet'),
        );
        await tester.ensureVisible(walletButton);
        await tester.pumpAndSettle();
        await tester.tap(walletButton);
        await tester.pump();
        expect(openedUris, [
          Uri.parse('https://pay.google.com/gp/v/save/test-pass'),
        ]);

        // Manual refresh triggers a second fetch.
        final refreshButton = find.byKey(
          const Key('refresh_loyalty_code_button'),
        );
        await tester.ensureVisible(refreshButton);
        await tester.pumpAndSettle();
        await tester.tap(refreshButton);
        await tester.pumpAndSettle();
        expect(fetchCount, 2);

        // Simulate offline error on refresh -> shows offline banner + Retry.
        shouldFail = true;
        await tester.ensureVisible(refreshButton);
        await tester.pumpAndSettle();
        await tester.tap(refreshButton);
        await tester.pumpAndSettle();
        expect(
          find.text(
            'You appear to be offline. Check your connection and try again.',
          ),
          findsOneWidget,
        );
        final retryButton = find.byKey(const Key('loyalty_retry_button'));
        expect(retryButton, findsOneWidget);

        // Retry after recovering network succeeds.
        shouldFail = false;
        await tester.ensureVisible(retryButton);
        await tester.pumpAndSettle();
        await tester.tap(retryButton);
        await tester.pumpAndSettle();
        expect(fetchCount, 3);
        expect(find.byKey(const Key('loyalty_retry_button')), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      },
    );

    testWidgets('acquires ScreenWakeLock on open and releases on dispose', (
      tester,
    ) async {
      final controller = buildController();
      addTearDown(controller.dispose);
      final wakeLock = _FakeWakeLock();

      await pumpCardsView(tester, controller: controller, wakeLock: wakeLock);
      expect(wakeLock.acquireCount, 1);
      expect(wakeLock.releaseCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(wakeLock.acquireCount, 2);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(wakeLock.releaseCount, 1);
    });

    testWidgets(
      'rejects unsafe wallet pass URLs and shows copied SnackBar on clipboard fallback',
      (tester) async {
        bffClient.isConfigured = true;
        bffClient.connections = const [
          BffConnectionStatus(
            sourceId: 'rema',
            state: BffConnectionState.connected,
            capabilities: {SourceCapability.loyaltyCode},
          ),
        ];
        bffClient.onFetchLoyaltyCode = (sourceId, mode) async =>
            const LoyaltyCodePayload(
              sourceId: 'rema',
              chainName: 'Rema 1000',
              format: LoyaltyCodeFormat.qr,
              value: 'SAFE-UNSAFE-WALLET-TEST',
              mode: LoyaltyCodeMode.bonusId,
              walletPasses: [
                WalletPassLink(
                  platform: WalletPassPlatform.appleWallet,
                  url: 'javascript:alert(1)',
                  label: 'Unsafe Pass',
                ),
                WalletPassLink(
                  platform: WalletPassPlatform.googleWallet,
                  url: 'https://pay.google.com/gp/v/save/fallback-pass',
                  label: 'Add to Google Wallet',
                ),
              ],
            );

        final openedUris = <Uri>[];
        final controller = buildController();
        addTearDown(controller.dispose);

        await pumpCardsView(
          tester,
          controller: controller,
          wakeLock: _FakeWakeLock(),
          openUrl: (uri) async {
            openedUris.add(uri);
            return false; // Simulate mobile clipboard fallback.
          },
        );

        // Tap unsafe wallet pass -> ignored, openUrl not called, no SnackBar.
        final unsafeButton = find.byKey(
          const Key('wallet_pass_button_appleWallet'),
        );
        await tester.ensureVisible(unsafeButton);
        await tester.pumpAndSettle();
        await tester.tap(unsafeButton);
        await tester.pumpAndSettle();
        expect(openedUris, isEmpty);
        expect(find.byType(SnackBar), findsNothing);

        // Tap valid HTTPS wallet pass -> openUrl returns false -> shows SnackBar.
        final safeButton = find.byKey(
          const Key('wallet_pass_button_googleWallet'),
        );
        await tester.ensureVisible(safeButton);
        await tester.pumpAndSettle();
        await tester.tap(safeButton);
        await tester.pumpAndSettle();
        expect(openedUris, [
          Uri.parse('https://pay.google.com/gp/v/save/fallback-pass'),
        ]);
        expect(
          find.text(
            'Wallet pass link copied: https://pay.google.com/gp/v/save/fallback-pass',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('does not offer add, edit, or delete for manual barcodes', (
      tester,
    ) async {
      final controller = buildController();
      addTearDown(controller.dispose);

      await pumpCardsView(
        tester,
        controller: controller,
        wakeLock: _FakeWakeLock(),
      );

      expect(find.byKey(const Key('loyalty_cards_add_button')), findsNothing);
      expect(
        find.byKey(const Key('empty_add_manual_card_button')),
        findsNothing,
      );
      expect(find.byKey(const Key('edit_manual_card_button')), findsNothing);
      expect(find.byKey(const Key('delete_manual_card_button')), findsNothing);
      expect(find.text('Connect a store'), findsOneWidget);
    });

    testWidgets(
      'empty state Connect a store navigates to /import when loyaltyCards is enabled',
      (tester) async {
        final controller = buildController();
        addTearDown(controller.dispose);
        final modules = FeatureModuleRegistry.parse(
          File(featureModuleCatalogAsset).readAsStringSync(),
        );
        final router = GoRouter(
          initialLocation: '/cards',
          routes: [
            GoRoute(
              path: '/cards',
              builder: (context, state) => LoyaltyCardsView(
                controller: controller,
                wakeLock: _FakeWakeLock(),
              ),
            ),
            GoRoute(
              path: '/import',
              builder: (context, state) => const Scaffold(body: Text('Import')),
            ),
            GoRoute(
              path: '/settings',
              builder: (context, state) =>
                  const Scaffold(body: Text('Settings')),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en')],
            path: 'assets/translations',
            assetLoader: translationLoader,
            fallbackLocale: const Locale('en'),
            startLocale: const Locale('en'),
            saveLocale: false,
            child: FeatureModuleScope(
              modules: modules,
              child: Builder(
                builder: (context) => MaterialApp.router(
                  localizationsDelegates: context.localizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                  routerConfig: router,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('empty_connect_store_button')));
        await tester.pumpAndSettle();

        expect(find.text('Import'), findsOneWidget);
        expect(find.text('Settings'), findsNothing);
      },
    );

    testWidgets(
      'on Web, empty state hides Connect a store when storePurchaseSync is off even if loyaltyCards is on',
      (tester) async {
        final controller = LoyaltyCardsController(
          authService,
          cardStore,
          bffClient,
          const IntegrationAvailabilityEvaluator(),
          SourceAdapterRegistry(const []),
          Logger(level: Level.off),
          storePurchaseSyncEnabledOverride: false,
          isWebOverride: true,
        );
        addTearDown(controller.dispose);
        final baseModules = FeatureModuleRegistry.parse(
          File(featureModuleCatalogAsset).readAsStringSync(),
          remoteEnabled: (key) => key != 'module_store_purchase_sync',
        );

        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en')],
            path: 'assets/translations',
            assetLoader: translationLoader,
            fallbackLocale: const Locale('en'),
            startLocale: const Locale('en'),
            saveLocale: false,
            child: FeatureModuleScope(
              modules: baseModules,
              child: Builder(
                builder: (context) => MaterialApp(
                  localizationsDelegates: context.localizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                  home: LoyaltyCardsView(
                    controller: controller,
                    wakeLock: _FakeWakeLock(),
                    isWebOverride: true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No loyalty cards yet'), findsOneWidget);
        expect(
          find.byKey(const Key('empty_connect_store_button')),
          findsNothing,
        );
      },
    );
  });

  group('MethodChannelScreenWakeLock', () {
    const channel = MethodChannel(MethodChannelScreenWakeLock.channelName);

    test(
      'invokes acquire and release on com.foodsavr.app/screen_wake_lock and ignores channel errors',
      () async {
        final methods = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              methods.add(call.method);
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );

        final wakeLock = MethodChannelScreenWakeLock();
        await wakeLock.acquire();
        await wakeLock.release();
        expect(methods, ['acquire', 'release']);

        // MissingPluginException when handler is absent does not throw.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        await expectLater(wakeLock.acquire(), completes);
        await expectLater(wakeLock.release(), completes);

        // PlatformException is swallowed gracefully.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              throw PlatformException(code: 'UNAVAILABLE');
            });
        await expectLater(wakeLock.acquire(), completes);
        await expectLater(wakeLock.release(), completes);
      },
    );
  });
}
