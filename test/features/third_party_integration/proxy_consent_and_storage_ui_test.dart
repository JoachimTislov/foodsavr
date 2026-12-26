import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart' hide Key;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/contracts/product_enrichment.dart';
import 'package:foodsavr/features/third_party_integration/adapters/rema_adapter.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/credential_storage_mode.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/credential_storage_preferences.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_capabilities_cache.dart';
import 'package:foodsavr/features/third_party_integration/services/oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/features/third_party_integration/widgets/connections_list.dart';
import 'package:foodsavr/features/third_party_integration/widgets/credential_storage_card.dart';
import 'package:foodsavr/features/third_party_integration/widgets/proxy_consent_sheet.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart'; // ignore: depend_on_referenced_packages

import '../../helpers/test_translation_loader.dart';
import 'support/fake_accounts.dart';
import 'support/fake_web_view_platform.dart';

class _FakeUiBffClient implements IIntegrationBffClient {
  @override
  bool get isConfigured => true;

  @override
  Uri? get baseUri => Uri.parse('https://bff.foodsavr.example');

  final Map<String, BffConnectionStatus> remote = {};
  final List<String> handoffSources = [];
  final List<String> disconnectSources = [];
  int listCalls = 0;
  int capabilityCalls = 0;
  CapabilitiesSnapshot? capabilitiesSnapshot;
  Object? capabilitiesError;

  @override
  Future<List<BffConnectionStatus>> listConnections() async {
    listCalls++;
    return remote.values.toList();
  }

  @override
  Future<BffConnectionStatus> getConnectionStatus(String sourceId) async =>
      remote[sourceId] ??
      BffConnectionStatus(
        sourceId: sourceId,
        state: BffConnectionState.disconnected,
      );

  @override
  Future<CapabilitiesSnapshot> fetchCapabilities() async {
    capabilityCalls++;
    if (capabilitiesError != null) throw capabilitiesError!;
    return capabilitiesSnapshot ??
        CapabilitiesSnapshot.empty(DateTime.utc(2026, 12, 22, 12));
  }

  @override
  Future<void> handoffTokens({
    required String sourceId,
    required String accessToken,
    required String refreshToken,
    String? idToken,
    DateTime? expiresAt,
    required String consentVersion,
  }) async {
    handoffSources.add(sourceId);
    remote[sourceId] = BffConnectionStatus(
      sourceId: sourceId,
      state: BffConnectionState.connected,
    );
  }

  @override
  Future<void> disconnect(String sourceId) async {
    disconnectSources.add(sourceId);
    remote.remove(sourceId);
  }

  @override
  Future<LoyaltyCodePayload> fetchLoyaltyCode(
    String sourceId, {
    LoyaltyCodeMode? mode,
  }) => throw UnimplementedError();

  @override
  Future<TransactionPage> listTransactions(
    String sourceId, {
    String? since,
    bool forceRefresh = false,
  }) => throw UnimplementedError();

  @override
  Future<ProductEnrichmentHint?> lookupProductEnrichment(String gtin) async =>
      null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];
  final logger = Logger(level: Level.off);

  late FakeAccounts accounts;
  late SecureStorage storage;
  late StoreCredentials credentials;
  late CredentialStoragePreferences prefs;
  late IntegrationCapabilitiesCache capabilitiesCache;
  late _FakeUiBffClient bffClient;
  late List<http.Request> storeHttpRequests;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    dotenv.loadFromString(
      envString: '''
REMA_CLIENT_ID=test
REMA_REDIRECT_URL=https://app.example/callback
REMA_TOKEN_URL=https://store.example/token
REMA_REVOCATION_URL=https://store.example/revoke
''',
    );
  });

  Future<OAuthController> arrange({required bool isWeb}) async {
    FlutterSecureStorage.setMockInitialValues({});
    WebViewPlatform.instance = FakeWebViewPlatform();
    storeHttpRequests = [];
    accounts = FakeAccounts();
    storage = SecureStorage(const FlutterSecureStorage(), auth: accounts.auth);
    credentials = StoreCredentials(
      storage,
      MockClient((request) async {
        storeHttpRequests.add(request);
        return http.Response('', 200);
      }),
      logger,
    );
    prefs = CredentialStoragePreferences(InMemoryLocalKeyValueStore());
    capabilitiesCache = IntegrationCapabilitiesCache();
    bffClient = _FakeUiBffClient();
    await accounts.use(FakeAccounts.user('user-a'));

    final oauth = OAuthService(logger, storage, credentials: credentials);
    return OAuthController(
      oauth,
      logger,
      sources: SourceAdapterRegistry([RemaAdapter(oauth, bffClient)]),
      bffClient: bffClient,
      capabilitiesCache: capabilitiesCache,
      storagePreferences: prefs,
      isWebOverride: isWeb,
    );
  }

  Future<void> pumpConnections(
    WidgetTester tester,
    OAuthController controller, {
    double width = 390,
    GoRouter? router,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: TestTranslationLoader(),
        fallbackLocale: const Locale('en'),
        child: Builder(
          builder: (context) => router == null
              ? MaterialApp(
                  localizationsDelegates: context.localizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                  home: Scaffold(
                    body: SingleChildScrollView(
                      child: OAuthConnectionsList(controller: controller),
                    ),
                  ),
                )
              : MaterialApp.router(
                  routerConfig: router,
                  localizationsDelegates: context.localizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('ProxyConsentSheet displays all 4 disclosure points and host', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: TestTranslationLoader(),
        fallbackLocale: const Locale('en'),
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: Scaffold(
              body: Builder(
                builder: (innerContext) => FilledButton(
                  onPressed: () async {
                    result = await ProxyConsentSheet.show(
                      innerContext,
                      bffHost: 'bff.foodsavr.example',
                    );
                  },
                  child: const Text('open'), // l10n-ignore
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

    expect(find.textContaining('bff.foodsavr.example'), findsOneWidget);
    expect(find.textContaining('encrypted sign-in tokens'), findsOneWidget);
    expect(find.textContaining('device-only mode'), findsOneWidget);
    expect(find.textContaining('optional'), findsOneWidget);

    await tester.tap(
      find.widgetWithText(FilledButton, 'I understand & enable server sync'),
    );
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets(
    'mobile storage toggle requires consent, hands off tokens, and purges on switch back',
    (tester) async {
      final controller = await arrange(isWeb: false);
      await credentials.save(
        Provider.rema,
        accessToken: 'local-access',
        refreshToken: 'local-refresh',
        accessTokenExpiration: DateTime.utc(2099, 1, 1),
      );
      await pumpConnections(tester, controller);

      expect(find.byType(CredentialStorageCard), findsOneWidget);
      expect(find.text('Connected · On this phone'), findsOneWidget);

      // Tapping server sync opens ProxyConsentSheet first.
      await tester.tap(find.text('Store on server (PWA & cross-device sync)'));
      await tester.pumpAndSettle();
      expect(find.text('Before enabling server sync'), findsOneWidget);

      // Canceling keeps deviceOnly.
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(controller.storageMode, CredentialStorageMode.deviceOnly);
      expect(bffClient.handoffSources, isEmpty);

      // Confirming hands off tokens without calling store revocation.
      await tester.tap(find.text('Store on server (PWA & cross-device sync)'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'I understand & enable server sync'),
      );
      await tester.pumpAndSettle();

      expect(controller.storageMode, CredentialStorageMode.serverBff);
      expect(bffClient.handoffSources, ['rema']);
      expect(storeHttpRequests, isEmpty);
      expect(find.text('Connected · Synced via server'), findsOneWidget);
      expect(find.text('Disconnect & delete tokens'), findsOneWidget);

      // Switching back to device-only confirms purge and deletes server tokens.
      await tester.tap(find.text('Keep on this phone (device-only)'));
      await tester.pumpAndSettle();
      expect(find.text('Switch to device-only?'), findsOneWidget);

      await tester.tap(
        find.widgetWithText(FilledButton, 'Switch & delete server tokens'),
      );
      await tester.pumpAndSettle();

      expect(controller.storageMode, CredentialStorageMode.deviceOnly);
      expect(bffClient.disconnectSources, ['rema']);
      expect(find.text('Not connected'), findsOneWidget);
    },
  );

  testWidgets(
    'Web/PWA renders live BFF status, allows server disconnect, and never opens WebView',
    (tester) async {
      final controller = await arrange(isWeb: true);
      bffClient.remote['rema'] = const BffConnectionStatus(
        sourceId: 'rema',
        state: BffConnectionState.connected,
        memberLabel: 'Loyalty member',
      );

      final navigated = <String>[];
      final router = GoRouter(
        initialLocation: '/settings',
        routes: [
          GoRoute(
            path: '/settings',
            builder: (_, _) => Scaffold(
              body: SingleChildScrollView(
                child: OAuthConnectionsList(controller: controller),
              ),
            ),
            routes: [
              GoRoute(
                path: 'web-view',
                builder: (_, state) {
                  navigated.add(state.uri.toString());
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await pumpConnections(tester, controller, width: 1024, router: router);

      // Storage toggle is hidden on Web/PWA.
      expect(find.byType(CredentialStorageCard), findsNothing);
      expect(find.text('Connected · Synced via server'), findsOneWidget);
      expect(find.text('Loyalty member'), findsOneWidget);

      // Disconnects directly from Web/PWA with server deletion copy.
      await tester.tap(
        find.widgetWithText(OutlinedButton, 'Disconnect & delete tokens'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Disconnect Rema?'), findsOneWidget);
      expect(
        find.textContaining('permanently delete its stored tokens'),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Disconnect & delete tokens'),
      );
      await tester.pumpAndSettle();

      expect(bffClient.disconnectSources, ['rema']);
      expect(find.text('Not connected'), findsOneWidget);
      expect(find.textContaining('FoodSavr mobile app'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Connect'), findsNothing);
      expect(navigated, isEmpty);
    },
  );

  testWidgets(
    'unconnected user sees Temporarily unavailable without Connect when store is quarantined',
    (tester) async {
      final controller = await arrange(isWeb: false);
      capabilitiesCache.update(
        CapabilitiesSnapshot(
          fetchedAt: DateTime.utc(2026, 12, 22, 13, 0),
          stores: {
            'rema': const StoreCapabilities(
              sourceId: 'rema',
              storeState: CapabilityState(
                availability: CapabilityAvailability.quarantined,
                reason: CapabilityReason.transientOutage,
              ),
            ),
          },
        ),
      );

      await pumpConnections(tester, controller);

      expect(find.text('Rema'), findsOneWidget);
      expect(find.text('Temporarily unavailable'), findsOneWidget);
      expect(
        find.textContaining('New connections are paused right now'),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Connect'), findsNothing);
      expect(bffClient.listCalls, 0);
      expect(bffClient.capabilityCalls, 0);
    },
  );

  testWidgets(
    'already-connected user sees Temporarily unavailable and can still disconnect when store is quarantined',
    (tester) async {
      final controller = await arrange(isWeb: false);
      await prefs.setStorageMode('user-a', CredentialStorageMode.serverBff);
      await prefs.recordConsent('user-a', bffHost: 'bff.foodsavr.example');
      bffClient.remote['rema'] = const BffConnectionStatus(
        sourceId: 'rema',
        state: BffConnectionState.connected,
      );
      bffClient.capabilitiesSnapshot = CapabilitiesSnapshot(
        fetchedAt: DateTime.utc(2026, 12, 22, 13, 0),
        stores: {
          'rema': const StoreCapabilities(
            sourceId: 'rema',
            storeState: CapabilityState(
              availability: CapabilityAvailability.quarantined,
              reason: CapabilityReason.probeFailure,
            ),
          ),
        },
      );

      await pumpConnections(tester, controller);

      expect(find.text('Rema'), findsOneWidget);
      expect(find.text('Temporarily unavailable'), findsOneWidget);
      expect(find.textContaining('Your connection is kept'), findsOneWidget);
      final disconnectButton = find.widgetWithText(
        OutlinedButton,
        'Disconnect & delete tokens',
      );
      expect(disconnectButton, findsOneWidget);
      expect(tester.widget<OutlinedButton>(disconnectButton).enabled, isTrue);

      await tester.ensureVisible(disconnectButton);
      await tester.pumpAndSettle();
      await tester.tap(disconnectButton);
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Disconnect & delete tokens'),
      );
      await tester.pumpAndSettle();

      expect(bffClient.disconnectSources, ['rema']);
      expect(bffClient.remote, isEmpty);
    },
  );

  testWidgets(
    'per-capability isolation keeps Connect active when only loyaltyRotatingQr is quarantined, '
    'while store manualOverride disabled hides Connect',
    (tester) async {
      final controller = await arrange(isWeb: false);
      capabilitiesCache.update(
        CapabilitiesSnapshot(
          fetchedAt: DateTime.utc(2026, 12, 22, 13, 0),
          stores: {
            'rema': const StoreCapabilities(
              sourceId: 'rema',
              storeState: CapabilityState.enabled,
              capabilities: {
                IntegrationCapabilityKey.loyaltyRotatingQr: CapabilityState(
                  availability: CapabilityAvailability.quarantined,
                  reason: CapabilityReason.transientOutage,
                ),
                IntegrationCapabilityKey.receipts: CapabilityState.enabled,
              },
            ),
          },
        ),
      );

      await pumpConnections(tester, controller);

      expect(find.text('Not connected'), findsOneWidget);
      expect(find.text('Temporarily unavailable'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Connect'), findsOneWidget);

      capabilitiesCache.update(
        CapabilitiesSnapshot(
          fetchedAt: DateTime.utc(2026, 12, 22, 13, 5),
          stores: {
            'rema': const StoreCapabilities(
              sourceId: 'rema',
              storeState: CapabilityState(
                availability: CapabilityAvailability.disabled,
                reason: CapabilityReason.manualOverride,
              ),
              capabilities: {
                IntegrationCapabilityKey.receipts: CapabilityState.enabled,
              },
            ),
          },
        ),
      );
      await controller.loadConnections();
      await tester.pumpAndSettle();

      expect(find.text('Temporarily unavailable'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Connect'), findsNothing);
      expect(bffClient.listCalls, 0);
      expect(bffClient.capabilityCalls, 0);
    },
  );
}
