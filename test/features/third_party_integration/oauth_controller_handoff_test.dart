import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/contracts/product_enrichment.dart';
import 'package:foodsavr/features/third_party_integration/adapters/rema_adapter.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/credential_storage_mode.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/credential_storage_preferences.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_capabilities_cache.dart';
import 'package:foodsavr/features/third_party_integration/services/oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart'; // ignore: depend_on_referenced_packages

import 'support/fake_accounts.dart';
import 'support/fake_web_view_platform.dart';

class _FakeBffClient implements IIntegrationBffClient {
  _FakeBffClient({this.configured = true, Uri? baseUri})
    : baseUri = configured
          ? (baseUri ?? Uri.parse('https://bff.foodsavr.example'))
          : null;

  final bool configured;

  @override
  bool get isConfigured => configured;

  @override
  final Uri? baseUri;

  final Map<String, BffConnectionStatus> remote = {};
  final List<
    ({
      String sourceId,
      String accessToken,
      String refreshToken,
      String consentVersion,
    })
  >
  handoffs = [];
  final List<String> disconnects = [];
  int listCalls = 0;
  int capabilityCalls = 0;

  SourceException? listError;
  SourceException? handoffError;
  SourceException? disconnectError;
  CapabilitiesSnapshot? capabilitiesSnapshot;
  Object? capabilitiesError;

  @override
  Future<List<BffConnectionStatus>> listConnections() async {
    listCalls++;
    if (listError != null) throw listError!;
    return remote.values.toList();
  }

  @override
  Future<BffConnectionStatus> getConnectionStatus(String sourceId) async {
    if (listError != null) throw listError!;
    return remote[sourceId] ??
        BffConnectionStatus(
          sourceId: sourceId,
          state: BffConnectionState.disconnected,
        );
  }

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
    if (handoffError != null) throw handoffError!;
    handoffs.add((
      sourceId: sourceId,
      accessToken: accessToken,
      refreshToken: refreshToken,
      consentVersion: consentVersion,
    ));
    remote[sourceId] = BffConnectionStatus(
      sourceId: sourceId,
      state: BffConnectionState.connected,
      updatedAt: DateTime.utc(2026, 12, 22, 12),
    );
  }

  @override
  Future<void> disconnect(String sourceId) async {
    if (disconnectError != null) throw disconnectError!;
    disconnects.add(sourceId);
    if (!remote.containsKey(sourceId)) {
      throw const SourceException(SourceErrorKind.notConnected);
    }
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
  final logger = Logger(level: Level.off);

  late FakeAccounts accounts;
  late SecureStorage storage;
  late StoreCredentials credentials;
  late InMemoryLocalKeyValueStore kvStore;
  late CredentialStoragePreferences prefs;
  late _FakeBffClient bffClient;
  late List<http.Request> httpRequests;

  setUp(() async {
    dotenv.loadFromString(
      envString: '''
REMA_CLIENT_ID=test
REMA_REDIRECT_URL=https://app.example/callback
REMA_AUTHORIZATION_URL=https://store.example/authorize
REMA_TOKEN_URL=https://store.example/token
REMA_REVOCATION_URL=https://store.example/revoke
''',
    );
    FlutterSecureStorage.setMockInitialValues({});
    WebViewPlatform.instance = FakeWebViewPlatform();
    httpRequests = [];
    accounts = FakeAccounts();
    storage = SecureStorage(const FlutterSecureStorage(), auth: accounts.auth);
    credentials = StoreCredentials(
      storage,
      MockClient((request) async {
        httpRequests.add(request);
        return http.Response('', 200);
      }),
      logger,
    );
    kvStore = InMemoryLocalKeyValueStore();
    prefs = CredentialStoragePreferences(kvStore);
    bffClient = _FakeBffClient();
    await accounts.use(FakeAccounts.user('user-a'));
  });

  OAuthController makeController({
    bool? isWebOverride,
    bool? storePurchaseSyncEnabledOverride,
    _FakeBffClient? bff,
    IntegrationCapabilitiesCache? capabilitiesCache,
    Future<void> Function(String sourceId)? onSourceDisconnected,
    SourceAdapterRegistry? sources,
  }) {
    final oauth = OAuthService(logger, storage, credentials: credentials);
    return OAuthController(
      oauth,
      logger,
      sources:
          sources ??
          SourceAdapterRegistry([RemaAdapter(oauth, bff ?? bffClient)]),
      bffClient: bff ?? bffClient,
      capabilitiesCache: capabilitiesCache,
      storagePreferences: prefs,
      isWebOverride: isWebOverride ?? false,
      storePurchaseSyncEnabledOverride: storePurchaseSyncEnabledOverride,
      onSourceDisconnected: onSourceDisconnected,
    );
  }

  test(
    'Connection lifecycleState and backward-compatible Status map all 5 states',
    () {
      const local = Connection(
        sourceId: 'rema',
        accessToken: 'a',
        refreshToken: 'r',
        custody: CredentialCustody.localDevice,
        isWebOverride: false,
      );
      expect(local.lifecycleState, ConnectionLifecycleState.connectedLocal);
      expect(local.status, Status.connected);

      const server = Connection(
        sourceId: 'rema',
        connected: true,
        custody: CredentialCustody.serverBff,
        isWebOverride: true,
        hasBffStatus: true,
      );
      expect(server.lifecycleState, ConnectionLifecycleState.connectedServer);
      expect(server.status, Status.connected);
      expect(server.isAvailable, isTrue);

      const reconnect = Connection(
        sourceId: 'rema',
        issue: ConnectionIssue.reconnectRequired,
        custody: CredentialCustody.serverBff,
        isWebOverride: true,
        hasBffStatus: true,
      );
      expect(reconnect.lifecycleState, ConnectionLifecycleState.needsReconnect);
      expect(reconnect.status, Status.reconnect_required);

      const unavailable = Connection(
        sourceId: 'rema',
        issue: ConnectionIssue.temporarilyUnavailable,
        custody: CredentialCustody.serverBff,
        isWebOverride: true,
        hasBffStatus: true,
      );
      expect(unavailable.lifecycleState, ConnectionLifecycleState.unavailable);
      expect(unavailable.status, Status.unavailable);

      const disconnected = Connection(
        sourceId: 'rema',
        custody: CredentialCustody.none,
        isWebOverride: true,
        hasBffStatus: true,
      );
      expect(
        disconnected.lifecycleState,
        ConnectionLifecycleState.disconnected,
      );
      expect(disconnected.status, Status.not_configured);

      const webWithoutBff = Connection(sourceId: 'rema', isWebOverride: true);
      expect(webWithoutBff.status, Status.mobile_only);
      expect(webWithoutBff.isAvailable, isFalse);
    },
  );

  test(
    'switching deviceOnly -> serverBff requires consent, hands off tokens, and clears local storage WITHOUT store revocation',
    () async {
      await credentials.save(
        Provider.rema,
        accessToken: 'local-access',
        refreshToken: 'local-refresh',
        idToken: 'local-id',
        accessTokenExpiration: DateTime.utc(2099, 1, 1),
      );
      final controller = makeController();
      await controller.loadConnections();

      expect(controller.storageMode, CredentialStorageMode.deviceOnly);
      expect(controller.needsProxyConsent, isTrue);
      expect(
        controller.connections.single.lifecycleState,
        ConnectionLifecycleState.connectedLocal,
      );

      // Blocked without consent.
      final blocked = await controller.switchStorageMode(
        CredentialStorageMode.serverBff,
      );
      expect(blocked, isFalse);
      expect(controller.storageMode, CredentialStorageMode.deviceOnly);
      expect(bffClient.handoffs, isEmpty);
      expect(
        await storage.read(Provider.rema, Key.refresh_token),
        'local-refresh',
      );

      // Allowed with consent: hands off and wipes local keys without revoking!
      final switched = await controller.switchStorageMode(
        CredentialStorageMode.serverBff,
        consentAccepted: true,
      );
      expect(switched, isTrue);
      expect(controller.storageMode, CredentialStorageMode.serverBff);
      expect(controller.needsProxyConsent, isFalse);
      expect(bffClient.handoffs, hasLength(1));
      expect(bffClient.handoffs.single.sourceId, 'rema');
      expect(bffClient.handoffs.single.accessToken, 'local-access');
      expect(bffClient.handoffs.single.refreshToken, 'local-refresh');
      expect(
        bffClient.handoffs.single.consentVersion,
        currentProxyConsentVersion,
      );

      // Critical: store revocation endpoint MUST NOT be called during handoff!
      expect(httpRequests, isEmpty);
      expect(await storage.read(Provider.rema, Key.access_token), isNull);
      expect(await storage.read(Provider.rema, Key.refresh_token), isNull);
      expect(
        controller.connections.single.lifecycleState,
        ConnectionLifecycleState.connectedServer,
      );
    },
  );

  test(
    'switching serverBff -> deviceOnly immediately purges server tokens and notifies hook',
    () async {
      await prefs.setStorageMode('user-a', CredentialStorageMode.serverBff);
      await prefs.recordConsent('user-a', bffHost: 'bff.foodsavr.example');
      bffClient.remote['rema'] = const BffConnectionStatus(
        sourceId: 'rema',
        state: BffConnectionState.connected,
      );
      final invalidated = <String>[];
      final controller = makeController(
        onSourceDisconnected: (id) async => invalidated.add(id),
      );
      await controller.loadConnections();

      final switched = await controller.switchStorageMode(
        CredentialStorageMode.deviceOnly,
      );
      expect(switched, isTrue);
      expect(controller.storageMode, CredentialStorageMode.deviceOnly);
      expect(bffClient.disconnects, ['rema']);
      expect(bffClient.remote, isEmpty);
      expect(invalidated, ['rema']);
      expect(
        controller.connections.single.lifecycleState,
        ConnectionLifecycleState.disconnected,
      );
    },
  );

  test(
    'switchStorageMode surfaces purge failure without lying that purge succeeded',
    () async {
      await prefs.setStorageMode('user-a', CredentialStorageMode.serverBff);
      await prefs.recordConsent('user-a', bffHost: 'bff.foodsavr.example');
      bffClient.remote['rema'] = const BffConnectionStatus(
        sourceId: 'rema',
        state: BffConnectionState.connected,
      );
      bffClient.disconnectError = const SourceException(
        SourceErrorKind.unavailable,
        'BFF offline',
      );
      final controller = makeController();
      await controller.loadConnections();

      final switched = await controller.switchStorageMode(
        CredentialStorageMode.deviceOnly,
      );
      expect(switched, isFalse);
      expect(controller.storageMode, CredentialStorageMode.serverBff);
      expect(controller.storageSwitchError, isNotNull);
    },
  );

  test(
    'hybrid mobile connect routes locally in deviceOnly and hands off in serverBff',
    () async {
      final oauth = OAuthService(logger, storage, credentials: credentials);
      final fakeAdapter = _FakeConnectableAdapter(
        id: 'rema',
        onConnect: () async {
          await credentials.save(
            Provider.rema,
            accessToken: 'fresh-access',
            refreshToken: 'fresh-refresh',
            accessTokenExpiration: DateTime.utc(2099, 1, 1),
          );
        },
        onRead: () => oauth.getConnection(Provider.rema),
        onDisconnect: ({account}) =>
            oauth.disconnect(Provider.rema, account: account),
      );

      // 1. deviceOnly mode: stays strictly local.
      final localController = makeController(
        sources: SourceAdapterRegistry([fakeAdapter]),
      );
      await localController.loadConnections();
      await localController.connect('rema');

      expect(bffClient.handoffs, isEmpty);
      expect(
        await storage.read(Provider.rema, Key.refresh_token),
        'fresh-refresh',
      );
      expect(
        localController.connections.single.lifecycleState,
        ConnectionLifecycleState.connectedLocal,
      );

      // Reset local storage for serverBff connect test.
      await credentials.clearLocalGrant(Provider.rema);
      await prefs.setStorageMode('user-a', CredentialStorageMode.serverBff);
      await prefs.recordConsent('user-a', bffHost: 'bff.foodsavr.example');

      final serverController = makeController(
        sources: SourceAdapterRegistry([fakeAdapter]),
      );
      await serverController.loadConnections();
      await serverController.connect('rema');

      expect(bffClient.handoffs, hasLength(1));
      expect(bffClient.handoffs.single.refreshToken, 'fresh-refresh');
      expect(httpRequests, isEmpty);
      expect(await storage.read(Provider.rema, Key.access_token), isNull);
      expect(await storage.read(Provider.rema, Key.refresh_token), isNull);
      expect(
        serverController.connections.single.lifecycleState,
        ConnectionLifecycleState.connectedServer,
      );
    },
  );

  test(
    'hybrid mobile connect in serverBff surfaces handoff failure cleanly',
    () async {
      await prefs.setStorageMode('user-a', CredentialStorageMode.serverBff);
      await prefs.recordConsent('user-a', bffHost: 'bff.foodsavr.example');
      bffClient.handoffError = const SourceException(
        SourceErrorKind.unavailable,
        'BFF timeout',
      );
      final oauth = OAuthService(logger, storage, credentials: credentials);
      final fakeAdapter = _FakeConnectableAdapter(
        id: 'rema',
        onConnect: () async {
          await credentials.save(
            Provider.rema,
            accessToken: 'temp-access',
            refreshToken: 'temp-refresh',
          );
        },
        onRead: () => oauth.getConnection(Provider.rema),
        onDisconnect: ({account}) =>
            oauth.disconnect(Provider.rema, account: account),
      );
      final controller = makeController(
        sources: SourceAdapterRegistry([fakeAdapter]),
      );
      await controller.loadConnections();
      await controller.connect('rema');

      expect(controller.connectionFailed, isTrue);
      expect(await storage.read(Provider.rema, Key.refresh_token), isNull);
      expect(
        controller.connections.single.lifecycleState,
        ConnectionLifecycleState.disconnected,
      );
    },
  );

  test(
    'Web/PWA reflects live BFF statuses, allows server disconnect, and never opens WebView or stores local tokens',
    () async {
      bffClient.remote['coop'] = const BffConnectionStatus(
        sourceId: 'coop',
        state: BffConnectionState.connected,
        memberLabel: 'Member #42',
      );
      bffClient.remote['rema'] = const BffConnectionStatus(
        sourceId: 'rema',
        state: BffConnectionState.needsReconnect,
      );
      bffClient.remote['trumf'] = const BffConnectionStatus(
        sourceId: 'trumf',
        state: BffConnectionState.unavailable,
      );
      final invalidated = <String>[];
      final controller = makeController(
        isWebOverride: true,
        onSourceDisconnected: (id) async => invalidated.add(id),
        sources: SourceAdapterRegistry.connectable(
          OAuthService(logger, storage, credentials: credentials),
        ),
      );
      await controller.loadConnections();

      expect(controller.canToggleStorageMode, isFalse);
      expect(controller.storageMode, CredentialStorageMode.serverBff);
      expect(
        controller.connections.map((c) => (c.sourceId, c.lifecycleState)),
        [
          ('coop', ConnectionLifecycleState.connectedServer),
          ('rema', ConnectionLifecycleState.needsReconnect),
          ('trumf', ConnectionLifecycleState.unavailable),
        ],
      );

      // Web connect is a safe no-op (#249).
      await controller.connect('rema');
      expect(bffClient.handoffs, isEmpty);

      // Web disconnect purges server tokens and triggers invalidation hook.
      await controller.disconnect('coop');
      expect(bffClient.disconnects, ['coop']);
      expect(invalidated, ['coop']);
      expect(
        controller.connections
            .singleWhere((c) => c.sourceId == 'coop')
            .lifecycleState,
        ConnectionLifecycleState.disconnected,
      );
    },
  );

  test(
    'Web/PWA marks connections unavailable when BFF is unreachable',
    () async {
      bffClient.listError = const SourceException(SourceErrorKind.unavailable);
      final controller = makeController(isWebOverride: true);
      await controller.loadConnections();

      expect(
        controller.connections.single.lifecycleState,
        ConnectionLifecycleState.unavailable,
      );
    },
  );

  test('Web/PWA without configured BFF keeps legacy empty list', () async {
    final controller = makeController(
      isWebOverride: true,
      bff: _FakeBffClient(configured: false),
      sources: SourceAdapterRegistry([
        _FakeConnectableAdapter(
          id: 'rema',
          onConnect: () async {},
          onRead: () async => null,
          onDisconnect: ({account}) async {},
        ),
      ]),
    );
    await controller.loadConnections();
    expect(controller.connections, isEmpty);
  });

  test(
    'cross-account isolation keeps storageMode and consent isolated per user',
    () async {
      await prefs.setStorageMode('user-a', CredentialStorageMode.serverBff);
      await prefs.recordConsent('user-a', bffHost: 'bff.foodsavr.example');

      final controller = makeController();
      await controller.loadConnections();
      expect(controller.storageMode, CredentialStorageMode.serverBff);
      expect(controller.needsProxyConsent, isFalse);

      await accounts.use(FakeAccounts.user('user-b'));
      await controller.loadConnections();
      expect(controller.storageMode, CredentialStorageMode.deviceOnly);
      expect(controller.needsProxyConsent, isTrue);
    },
  );

  test(
    'loadConnections in serverBff refreshes capabilities and survives non-fatal capability fetch failures',
    () async {
      await prefs.setStorageMode('user-a', CredentialStorageMode.serverBff);
      final fetchedAt = DateTime.utc(2026, 12, 22, 13, 0);
      bffClient.capabilitiesSnapshot = CapabilitiesSnapshot(
        fetchedAt: fetchedAt,
        stores: {
          'rema': const StoreCapabilities(
            sourceId: 'rema',
            storeState: CapabilityState(
              availability: CapabilityAvailability.quarantined,
              reason: CapabilityReason.transientOutage,
            ),
          ),
        },
      );
      final controller = makeController();
      await controller.loadConnections();

      expect(controller.capabilities, bffClient.capabilitiesSnapshot);
      expect(
        controller.storeDecision(controller.connections.single).availability,
        CapabilityAvailability.quarantined,
      );

      // Subsequent non-fatal failure preserves existing capabilities & connections.
      bffClient.capabilitiesError = const SourceException(
        SourceErrorKind.unavailable,
        'capabilities endpoint unreachable',
      );
      await controller.loadConnections();
      expect(controller.connections, hasLength(1));
      expect(controller.capabilities, bffClient.capabilitiesSnapshot);
    },
  );

  test(
    'quarantined or disabled store blocks new connect cleanly without authorizing or calling BFF in deviceOnly',
    () async {
      var connectCalls = 0;
      final oauth = OAuthService(logger, storage, credentials: credentials);
      final fakeAdapter = _FakeConnectableAdapter(
        id: 'rema',
        onConnect: () async {
          connectCalls++;
        },
        onRead: () => oauth.getConnection(Provider.rema),
        onDisconnect: ({account}) =>
            oauth.disconnect(Provider.rema, account: account),
      );

      for (final availability in [
        CapabilityAvailability.quarantined,
        CapabilityAvailability.disabled,
      ]) {
        connectCalls = 0;
        final cache = IntegrationCapabilitiesCache()
          ..update(
            CapabilitiesSnapshot(
              fetchedAt: DateTime.utc(2026, 12, 22, 13, 0),
              stores: {
                'rema': StoreCapabilities(
                  sourceId: 'rema',
                  storeState: CapabilityState(
                    availability: availability,
                    reason: availability == CapabilityAvailability.disabled
                        ? CapabilityReason.manualOverride
                        : CapabilityReason.probeFailure,
                  ),
                ),
              },
            ),
          );
        final controller = makeController(
          capabilitiesCache: cache,
          sources: SourceAdapterRegistry([fakeAdapter]),
        );
        await controller.loadConnections();
        expect(bffClient.listCalls, 0);
        expect(bffClient.capabilityCalls, 0);

        final decision = controller.storeDecision(
          controller.connections.single,
        );
        expect(decision.canStartNewConnection, isFalse);
        expect(decision.showTemporarilyUnavailable, isTrue);

        await controller.connect('rema');
        expect(connectCalls, 0);
        expect(controller.connectionFailed, isFalse);
        expect(controller.activeSource, isNull);
        expect(bffClient.handoffs, isEmpty);
      }
    },
  );

  test(
    'already-connected user can still disconnect and purge tokens when store is quarantined',
    () async {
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
              reason: CapabilityReason.schemaChanged,
            ),
          ),
        },
      );
      final invalidated = <String>[];
      final controller = makeController(
        onSourceDisconnected: (id) async => invalidated.add(id),
      );
      await controller.loadConnections();

      final decision = controller.storeDecision(controller.connections.single);
      expect(decision.showTemporarilyUnavailable, isTrue);
      expect(decision.canStartNewConnection, isFalse);
      expect(decision.canDisconnect, isTrue);

      await controller.disconnect('rema');
      expect(bffClient.disconnects, ['rema']);
      expect(bffClient.remote, isEmpty);
      expect(invalidated, ['rema']);
      expect(
        controller.connections.single.lifecycleState,
        ConnectionLifecycleState.disconnected,
      );
    },
  );

  test(
    'per-capability isolation allows receipts connect when only loyaltyRotatingQr is quarantined, '
    'while store-level manualOverride disabled blocks receipts connect',
    () async {
      var connectCalls = 0;
      final oauth = OAuthService(logger, storage, credentials: credentials);
      final fakeAdapter = _FakeConnectableAdapter(
        id: 'rema',
        onConnect: () async {
          connectCalls++;
          await credentials.save(
            Provider.rema,
            accessToken: 'a',
            refreshToken: 'r',
            accessTokenExpiration: DateTime.utc(2099, 1, 1),
          );
        },
        onRead: () => oauth.getConnection(Provider.rema),
        onDisconnect: ({account}) =>
            oauth.disconnect(Provider.rema, account: account),
      );

      final cache = IntegrationCapabilitiesCache()
        ..update(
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

      final controller = makeController(
        capabilitiesCache: cache,
        sources: SourceAdapterRegistry([fakeAdapter]),
      );
      await controller.loadConnections();
      expect(
        controller
            .storeDecision(controller.connections.single)
            .canStartNewConnection,
        isTrue,
      );
      await controller.connect('rema');
      expect(connectCalls, 1);

      // Now store-level manualOverride disabled overrides receipts: enabled.
      await credentials.clearLocalGrant(Provider.rema);
      cache.update(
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
      expect(
        controller
            .storeDecision(controller.connections.single)
            .canStartNewConnection,
        isFalse,
      );
      await controller.connect('rema');
      expect(connectCalls, 1);
      expect(bffClient.listCalls, 0);
      expect(bffClient.capabilityCalls, 0);
    },
  );

  test(
    'switching serverBff -> deviceOnly purges both locally known and remote-only BFF grants',
    () async {
      await prefs.recordConsent('user-a', bffHost: bffClient.baseUri!.host);
      await prefs.setStorageMode('user-a', CredentialStorageMode.serverBff);
      bffClient.remote['rema'] = const BffConnectionStatus(
        sourceId: 'rema',
        state: BffConnectionState.connected,
      );
      bffClient.remote['trumf'] = const BffConnectionStatus(
        sourceId: 'trumf',
        state: BffConnectionState.connected,
      );
      final controller = makeController();
      await controller.loadConnections();
      // Controller's registry only lists `rema`, while BFF also holds `trumf`.
      expect(controller.connections.map((c) => c.sourceId), ['rema']);

      final switched = await controller.switchStorageMode(
        CredentialStorageMode.deviceOnly,
      );

      expect(switched, isTrue);
      expect(controller.storageMode, CredentialStorageMode.deviceOnly);
      expect(bffClient.disconnects, containsAll(['rema', 'trumf']));
    },
  );

  test(
    'mobile deviceOnly and disabled storePurchaseSync make ZERO BFF calls and disable storage toggle',
    () async {
      await credentials.save(
        Provider.rema,
        accessToken: 'local-at',
        refreshToken: 'local-rt',
        accessTokenExpiration: DateTime.utc(2099, 1, 1),
      );
      bffClient.remote['rema'] = const BffConnectionStatus(
        sourceId: 'rema',
        state: BffConnectionState.connected,
      );

      // Mobile deviceOnly even with storePurchaseSync enabled -> zero BFF calls.
      final deviceOnlyController = makeController(
        isWebOverride: false,
        storePurchaseSyncEnabledOverride: true,
      );
      await deviceOnlyController.loadConnections();
      await deviceOnlyController.loadCapabilities();
      expect(deviceOnlyController.canToggleStorageMode, isTrue);
      expect(deviceOnlyController.connections.single.isConnected, isTrue);
      expect(bffClient.listCalls, 0);
      expect(bffClient.capabilityCalls, 0);

      // Even if preferences had serverBff saved, disabling storePurchaseSync keeps
      // mobile in deviceOnly with zero BFF calls and hides storage toggle.
      await prefs.setStorageMode('user-a', CredentialStorageMode.serverBff);
      final freeMobileController = makeController(
        isWebOverride: false,
        storePurchaseSyncEnabledOverride: false,
      );
      expect(freeMobileController.canToggleStorageMode, isFalse);
      await freeMobileController.loadConnections();
      await freeMobileController.loadCapabilities();
      expect(
        freeMobileController.storageMode,
        CredentialStorageMode.deviceOnly,
      );
      expect(
        await freeMobileController.switchStorageMode(
          CredentialStorageMode.serverBff,
          consentAccepted: true,
        ),
        isFalse,
      );
      expect(bffClient.listCalls, 0);
      expect(bffClient.capabilityCalls, 0);
      expect(bffClient.handoffs, isEmpty);

      // Web with storePurchaseSync disabled makes zero BFF calls and stays empty.
      final webDisabledController = makeController(
        isWebOverride: true,
        storePurchaseSyncEnabledOverride: false,
      );
      expect(webDisabledController.canToggleStorageMode, isFalse);
      await webDisabledController.loadConnections();
      await webDisabledController.loadCapabilities();
      expect(webDisabledController.connections, isEmpty);
      expect(bffClient.listCalls, 0);
      expect(bffClient.capabilityCalls, 0);
    },
  );
}

class _FakeConnectableAdapter implements SourceAdapter {
  _FakeConnectableAdapter({
    required this.id,
    required this.onConnect,
    required this.onRead,
    required this.onDisconnect,
  });

  @override
  final String id;
  final Future<void> Function() onConnect;
  final Future<Connection?> Function() onRead;
  final Future<void> Function({String? account}) onDisconnect;

  @override
  String get displayName => 'Rema';

  @override
  String get logoPath => 'assets/logos/rema.svg';

  @override
  Set<SourceCapability> get capabilities => const {
    SourceCapability.purchaseHistory,
  };

  @override
  bool get usesWebView => false;

  @override
  Future<Connection?> connection() => onRead();

  @override
  Future<void> connect() => onConnect();

  @override
  void cancelConnect() {}

  @override
  Future<void> disconnect({String? account}) => onDisconnect(account: account);

  @override
  Future<TransactionPage> listTransactions({String? since}) async =>
      const TransactionPage([]);
}
