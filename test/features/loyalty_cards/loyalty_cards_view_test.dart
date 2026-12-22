import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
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
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/services/screen_wake_lock.dart';
import 'package:foodsavr/views/loyalty_cards_view.dart';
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
      'shows empty state, validates manual EAN-13 checksum, saves card, and keeps pure white barcode surface in dark theme',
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
        expect(find.text('Add barcode manually'), findsOneWidget);
        expect(find.text('Connect a store'), findsOneWidget);

        await tester.tap(find.byKey(const Key('empty_add_manual_card_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('manual_card_chain_field')),
          'Rema 1000',
        );
        // Invalid check digit (7038010000018 instead of 7038010000010).
        await tester.enterText(
          find.byKey(const Key('manual_card_ean_field')),
          '7038010000018',
        );
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Invalid EAN-13 check digit. Please double-check the 13 digits.',
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('manual_card_save_button')));
        await tester.pumpAndSettle();
        // Sheet stays open due to validation failure.
        expect(find.byKey(const Key('manual_card_ean_field')), findsOneWidget);

        // Enter valid EAN-13 barcode.
        await tester.enterText(
          find.byKey(const Key('manual_card_ean_field')),
          '4006381333931',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('manual_card_save_button')));
        await tester.pumpAndSettle();

        expect(find.byType(Ean13BarcodeWidget), findsOneWidget);
        expect(find.text('Available offline'), findsOneWidget);

        // Verify pure white scanner surface even under ThemeMode.dark.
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

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(wakeLock.releaseCount, 1);
    });
  });

  test('web/manifest.json defines a valid PWA shortcut to ./cards', () {
    final manifestJson =
        jsonDecode(File('web/manifest.json').readAsStringSync())
            as Map<String, dynamic>;
    final shortcuts = manifestJson['shortcuts'] as List<dynamic>?;
    expect(shortcuts, isNotNull);
    expect(shortcuts, isNotEmpty);

    final cardsShortcut = shortcuts!.cast<Map<String, dynamic>>().firstWhere(
      (entry) => entry['url'] == './cards',
    );
    expect(
      cardsShortcut['name'],
      isA<String>().having((s) => s.isNotEmpty, 'non-empty', isTrue),
    );
    expect(
      cardsShortcut['short_name'],
      isA<String>().having((s) => s.isNotEmpty, 'non-empty', isTrue),
    );
    expect(
      cardsShortcut['icons'],
      isA<List<dynamic>>().having((l) => l.isNotEmpty, 'icons', isTrue),
    );
  });
}
