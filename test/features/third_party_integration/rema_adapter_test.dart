import 'dart:convert';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/features/third_party_integration/adapters/coop_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/rema_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/trumf_adapter.dart';
import 'package:foodsavr/features/third_party_integration/clients/integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_capabilities_cache.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/feature_modules.dart';
import '../../helpers/in_memory_preferences_repository.dart';
import 'support/fake_accounts.dart';

class _MockOAuthService extends Mock implements IOAuthService {}

class _MockAuthService extends Mock implements IAuthService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final logger = Logger(level: Level.off);
  late _MockAuthService auth;
  late _MockOAuthService oauth;
  late FakeAccounts accounts;
  late SecureStorage storage;
  late StoreCredentials credentials;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    auth = _MockAuthService();
    when(() => auth.getUserId()).thenReturn('user-1');
    oauth = _MockOAuthService();
    when(() => oauth.signedInAccount).thenReturn('user-1');
    when(() => oauth.signedInSession).thenReturn(('user-1', 1));
    accounts = FakeAccounts();
    storage = SecureStorage(const FlutterSecureStorage(), auth: accounts.auth);
    await accounts.use(FakeAccounts.user('user-1'));
    credentials = StoreCredentials(
      storage,
      MockClient((_) async => fail('unexpected store token call')),
      logger,
    );
  });

  IntegrationBffClient createBffClient(
    Future<http.Response> Function(http.Request request) handler, {
    String? baseUrl = 'https://bff.example.com',
    String? idToken = 'firebase-token',
    Duration timeout = const Duration(seconds: 5),
  }) => IntegrationBffClient(
    auth,
    MockClient(handler),
    logger,
    resolveBaseUrl: () => baseUrl,
    getIdToken: () async => idToken,
    timeout: timeout,
  );

  FeatureModuleResolver createStoreSyncResolver({required bool remoteEnabled}) {
    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    addTearDown(preferences.dispose);
    final registry = FeatureModuleRegistry([
      const FeatureModule(
        id: FeatureModuleIds.inventory,
        dependencies: [],
        costClass: 'onDevice',
        entitlement: 'standard',
        userHideable: false,
        trialable: false,
        killSwitchable: false,
        status: 'built',
      ),
      const FeatureModule(
        id: FeatureModuleIds.storePurchaseSync,
        dependencies: [FeatureModuleIds.inventory],
        costClass: 'cloud',
        entitlement: 'standard',
        userHideable: true,
        trialable: false,
        killSwitchable: true,
        remoteConfigKey: 'module_store_purchase_sync',
        status: 'built',
      ),
    ]);
    final remote = FeatureModuleRemoteConfig(null, {
      'module_store_purchase_sync': remoteEnabled,
    }, logger);
    final resolver = FeatureModuleResolver(registry, remote, preferences);
    addTearDown(resolver.dispose);
    return resolver;
  }

  RemaAdapter createAdapter(
    IntegrationBffClient bffClient, {
    StoreCredentials? creds,
    IntegrationCapabilitiesCache? capabilitiesCache,
    CapabilitiesSnapshot? capabilities,
    FeatureModuleResolver? modules,
  }) {
    final cache =
        capabilitiesCache ??
        (capabilities == null
            ? null
            : (IntegrationCapabilitiesCache()..update(capabilities)));
    return RemaAdapter(
      oauth,
      bffClient,
      credentials: creds ?? credentials,
      capabilitiesCache: cache,
      modules: modules,
    );
  }

  ImportService createImportService(
    RemaAdapter adapter, {
    StoreCredentials? creds,
  }) => ImportService(
    auth,
    logger,
    storage,
    MockClient((_) async => fail('unexpected direct HTTP call')),
    credentials: creds ?? credentials,
    sources: SourceAdapterRegistry([adapter]),
  );

  Matcher throwsSourceError(SourceErrorKind kind) => throwsA(
    isA<SourceException>().having((error) => error.kind, 'kind', kind),
  );

  group('Capabilities and registration', () {
    test(
      'advertises purchaseHistory and loyaltyCode and registers alongside Coop and Trumf',
      () {
        final bff = createBffClient(
          (_) async => http.Response('{}', 200),
          baseUrl: null,
        );
        final rema = createAdapter(bff);
        final registry = SourceAdapterRegistry.alphabetical([
          TrumfAdapter(oauth, bff),
          rema,
          CoopAdapter(oauth, bff),
        ]);

        expect(rema.id, 'rema');
        expect(rema.displayName, 'Rema');
        expect(rema.capabilities, {
          SourceCapability.purchaseHistory,
          SourceCapability.loyaltyCode,
        });
        expect(
          [for (final a in registry.adapters) a.id],
          ['coop', 'rema', 'trumf'],
        );
        expect(
          registry
              .withCapability(SourceCapability.purchaseHistory)
              .map((a) => a.id),
          ['coop', 'rema', 'trumf'],
        );
        expect(
          registry
              .withCapability(SourceCapability.loyaltyCode)
              .map((a) => a.id),
          ['coop', 'rema', 'trumf'],
        );
      },
    );
  });

  group('Cursor pagination and ImportService normalization', () {
    test(
      'fetches paginated Rema receipts through BFF and normalizes via IngestionPipeline',
      () async {
        final requestedUrls = <Uri>[];
        final bff = createBffClient((request) async {
          requestedUrls.add(request.url);
          expect(request.headers['authorization'], 'Bearer firebase-token');
          expect(request.url.path, '/integrations/rema/transactions');

          final since = request.url.queryParameters['since'];
          const headers = {'content-type': 'application/json; charset=utf-8'};
          if (since == null) {
            return http.Response(
              jsonEncode({
                'cursor': 'cursor-page-2',
                'transactions': [
                  {
                    'externalId': 'rema-rcpt-1',
                    'chain': 'Rema 1000',
                    'lines': [
                      {
                        'externalId': 'p1',
                        'name': 'Lettmelk',
                        'quantity': 2,
                        'barcode': '7038010000737',
                      },
                      {
                        'externalId': 'p-pending',
                        'name': 'Melk',
                        'quantity': 1,
                      },
                    ],
                  },
                ],
              }),
              200,
              headers: headers,
            );
          }

          if (since == 'cursor-page-2') {
            return http.Response(
              jsonEncode({
                'cursor': null,
                'transactions': [
                  {
                    'externalId': 'rema-rcpt-2',
                    'chain': 'Rema 1000',
                    'lines': [
                      {'externalId': 'p2', 'name': 'Grovbrød', 'quantity': 1},
                      {
                        'externalId': 'p-unknown',
                        'name': 'XXXX 9999',
                        'quantity': 1,
                      },
                    ],
                  },
                ],
              }),
              200,
              headers: headers,
            );
          }

          return http.Response('{"transactions": []}', 200, headers: headers);
        });

        final adapter = createAdapter(bff);
        final service = createImportService(adapter);

        const catalog = [
          CatalogProduct(
            id: 'cat-milk',
            name: 'Lettmelk',
            barcode: '7038010000737',
          ),
          CatalogProduct(id: 'cat-bread', name: 'Grovbrød'),
        ];

        final written = <Product>[];
        final seen = <String>{};
        final result = await service.importTransactions(
          catalog: catalog,
          seenTransactions: seen,
          saveProduct: (product) async {
            written.add(product);
            return product.copyWith(id: 'doc-${written.length}');
          },
        );

        expect(requestedUrls.map((u) => u.queryParameters['since']), [
          null,
          'cursor-page-2',
        ]);
        expect(written.map((p) => p.name), ['Lettmelk', 'Grovbrød']);
        expect(written.first.barcode, '7038010000737');
        expect(written.first.mappedFromProductId, 'cat-milk');
        expect(result.products, hasLength(2));

        final milkEval = result.evaluations.firstWhere(
          (e) => e.input.metadata.externalLineId == 'p1',
        );
        expect(milkEval.input.metadata.sourceId, 'rema');
        expect(milkEval.input.metadata.storeChain, 'Rema 1000');
        expect(milkEval.inventoryQuantity, 2);

        expect(result.pendingItems, hasLength(1));
        expect(
          result.pendingItems.single.input.metadata.externalLineId,
          'p-pending',
        );
        expect(result.rejectedItems, hasLength(1));
        expect(
          result.rejectedItems.single.rejectionReason,
          IngestionRejectionReason.lowConfidence,
        );
      },
    );
  });

  group('Typed errors and capability gating', () {
    test(
      'unconfigured BFF throws notConnected and ImportService skips cleanly',
      () async {
        final bff = createBffClient(
          (_) async => fail('must not make network calls'),
          baseUrl: null,
        );
        final adapter = createAdapter(bff);

        await expectLater(
          adapter.listTransactions(),
          throwsSourceError(SourceErrorKind.notConnected),
        );

        final result = await createImportService(adapter).importTransactions();
        expect(result.products, isEmpty);
        expect(result.sessionInvalidated, isFalse);
      },
    );

    test(
      'maps HTTP 401, 404, 429, 503, timeout, and malformed JSON cleanly',
      () async {
        Future<void> expectStatus(
          int status,
          SourceErrorKind expected, {
          String body = '{}',
        }) async {
          final adapter = createAdapter(
            createBffClient((_) async => http.Response(body, status)),
          );
          await expectLater(
            adapter.listTransactions(),
            throwsSourceError(expected),
          );
        }

        await expectStatus(401, SourceErrorKind.unauthorized);
        await expectStatus(404, SourceErrorKind.notConnected);
        await expectStatus(429, SourceErrorKind.rateLimited);
        await expectStatus(503, SourceErrorKind.unavailable);
        await expectStatus(
          200,
          SourceErrorKind.schemaChanged,
          body: 'not-valid-json',
        );
        await expectStatus(
          200,
          SourceErrorKind.schemaChanged,
          body: '{"unexpected": true}',
        );

        final timeoutAdapter = createAdapter(
          createBffClient(
            (_) => Future<http.Response>.delayed(
              const Duration(milliseconds: 50),
              () => http.Response('{}', 200),
            ),
            timeout: const Duration(milliseconds: 5),
          ),
        );
        await expectLater(
          timeoutAdapter.listTransactions(),
          throwsSourceError(SourceErrorKind.unavailable),
        );
      },
    );

    test(
      'throws unavailable without calling BFF when receipts capability is quarantined or Remote Config module is disabled',
      () async {
        var httpCalls = 0;
        final bff = createBffClient((request) async {
          if (request.url.path == '/integrations/capabilities') {
            return http.Response(
              jsonEncode({
                'fetchedAt': '2026-12-22T00:00:00Z',
                'stores': {
                  'rema': {
                    'capabilities': {
                      'receipts': {
                        'availability': 'quarantined',
                        'reason': 'schemaChanged',
                      },
                    },
                  },
                },
              }),
              200,
              headers: const {
                'content-type': 'application/json; charset=utf-8',
              },
            );
          }
          httpCalls++;
          return http.Response('{"transactions": []}', 200);
        });

        final cache = IntegrationCapabilitiesCache();
        final enabledModules = createStoreSyncResolver(remoteEnabled: true);
        final oauthController = OAuthController(
          oauth,
          logger,
          bffClient: bff,
          capabilitiesCache: cache,
          isWebOverride: true,
        );
        final cachedAdapter = createAdapter(
          bff,
          capabilitiesCache: cache,
          modules: enabledModules,
        );

        await cachedAdapter.listTransactions();
        expect(httpCalls, 1);

        await oauthController.loadCapabilities();
        expect(cache.current, isNotNull);

        await expectLater(
          cachedAdapter.listTransactions(),
          throwsSourceError(SourceErrorKind.unavailable),
        );
        expect(httpCalls, 1);

        final disabledModules = createStoreSyncResolver(remoteEnabled: false);
        final remoteDisabledAdapter = createAdapter(
          bff,
          capabilitiesCache: IntegrationCapabilitiesCache(),
          modules: disabledModules,
        );
        await expectLater(
          remoteDisabledAdapter.listTransactions(),
          throwsSourceError(SourceErrorKind.unavailable),
        );
        expect(httpCalls, 1);

        final disabledSnapshot = CapabilitiesSnapshot(
          fetchedAt: DateTime.utc(2026, 12, 22),
          stores: {
            'rema': const StoreCapabilities(
              sourceId: 'rema',
              storeState: CapabilityState(
                availability: CapabilityAvailability.disabled,
                reason: CapabilityReason.manualOverride,
              ),
            ),
          },
        );
        final disabledAdapter = createAdapter(
          bff,
          capabilities: disabledSnapshot,
          modules: enabledModules,
        );
        await expectLater(
          disabledAdapter.listTransactions(),
          throwsSourceError(SourceErrorKind.unavailable),
        );
        expect(httpCalls, 1);
      },
    );

    test(
      'connect() throws SourceException(unavailable) instead of AssertionError when REMA_* env vars are missing',
      () async {
        addTearDown(() {
          if (dotenv.isInitialized) dotenv.clean();
        });
        final bff = createBffClient((_) async => http.Response('{}', 200));
        final adapter = createAdapter(bff);

        if (dotenv.isInitialized) dotenv.clean();
        await expectLater(
          adapter.connect(),
          throwsSourceError(SourceErrorKind.unavailable),
        );

        dotenv.loadFromString(envString: '', isOptional: true);
        await expectLater(
          adapter.connect(),
          throwsSourceError(SourceErrorKind.unavailable),
        );
      },
    );
  });

  group('Account and session stability', () {
    test(
      'throws StoreAccountChanged if OAuth session changes mid-fetch',
      () async {
        var currentAccount = 'user-1';
        var currentSession = ('user-1', 1);
        when(() => oauth.signedInAccount).thenAnswer((_) => currentAccount);
        when(() => oauth.signedInSession).thenAnswer((_) => currentSession);

        final bff = createBffClient((_) async {
          currentAccount = 'user-2';
          currentSession = ('user-2', 2);
          return http.Response(
            jsonEncode({
              'transactions': [
                {
                  'externalId': 'rema-rcpt-1',
                  'chain': 'Rema 1000',
                  'lines': [
                    {'externalId': 'p1', 'name': 'Grovbrød', 'quantity': 1},
                  ],
                },
              ],
            }),
            200,
          );
        });

        final adapter = createAdapter(bff);
        await expectLater(
          adapter.listTransactions(),
          throwsA(isA<StoreAccountChanged>()),
        );
      },
    );

    test(
      'ImportService discards partial import when StoreCredentials account changes mid-fetch',
      () async {
        when(
          () => auth.getUserId(),
        ).thenAnswer((_) => accounts.auth.currentUser?.uid);

        final bff = createBffClient((_) async {
          await accounts.use(FakeAccounts.user('user-2'));
          return http.Response(
            jsonEncode({
              'transactions': [
                {
                  'externalId': 'rema-rcpt-2',
                  'chain': 'Rema 1000',
                  'lines': [
                    {'externalId': 'p1', 'name': 'Grovbrød', 'quantity': 1},
                  ],
                },
              ],
            }),
            200,
          );
        });

        final adapter = createAdapter(bff, creds: credentials);
        final service = createImportService(adapter, creds: credentials);

        final result = await service.importTransactions();
        expect(result.sessionInvalidated, isTrue);
        expect(result.products, isEmpty);
      },
    );
  });
}
