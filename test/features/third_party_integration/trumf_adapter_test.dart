import 'dart:convert';
import 'dart:io';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/product_enrichment.dart';
import 'package:foodsavr/features/third_party_integration/adapters/trumf_adapter.dart';
import 'package:foodsavr/features/third_party_integration/clients/integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_capabilities_cache.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/services/product_enrichment_fallback_service.dart';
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

class _FakeEnrichmentProvider implements ProductEnrichmentProvider {
  _FakeEnrichmentProvider(this.handler);

  final Future<ProductEnrichmentHint?> Function(String gtin) handler;
  final List<String> queriedGtins = [];

  @override
  String get id => 'fake-bff';

  @override
  Future<ProductEnrichmentHint?> lookupGtin(String gtin) {
    queriedGtins.add(gtin);
    return handler(gtin);
  }
}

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

  TrumfAdapter createAdapter(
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
    return TrumfAdapter(
      oauth,
      bffClient,
      credentials: creds,
      capabilitiesCache: cache,
      modules: modules,
    );
  }

  ImportService createImportService(
    TrumfAdapter adapter, {
    StoreCredentials? creds,
    ProductEnrichmentFallbackService? enrichmentFallback,
  }) => ImportService(
    auth,
    logger,
    storage,
    MockClient((_) async => fail('unexpected direct HTTP call')),
    credentials: creds,
    sources: SourceAdapterRegistry([adapter]),
    enrichmentFallback: enrichmentFallback,
  );

  Matcher throwsSourceError(SourceErrorKind kind) => throwsA(
    isA<SourceException>().having((error) => error.kind, 'kind', kind),
  );

  group('Capabilities and registration', () {
    test(
      'advertises purchaseHistory and loyaltyCode and registers in registry',
      () {
        final bff = createBffClient(
          (_) async => http.Response('{}', 200),
          baseUrl: null,
        );
        final adapter = createAdapter(bff);
        final registry = SourceAdapterRegistry.alphabetical([adapter]);

        expect(adapter.id, 'trumf');
        expect(adapter.displayName, 'Trumf');
        expect(adapter.capabilities, {
          SourceCapability.purchaseHistory,
          SourceCapability.loyaltyCode,
        });
        expect(
          registry
              .withCapability(SourceCapability.purchaseHistory)
              .map((a) => a.id),
          ['trumf'],
        );
        expect(
          registry
              .withCapability(SourceCapability.loyaltyCode)
              .map((a) => a.id),
          ['trumf'],
        );
      },
    );
  });

  group('Multi-page cursor pagination and ImportService normalization', () {
    test(
      'fetches paginated Trumf receipts across banners and normalizes via IngestionPipeline',
      () async {
        final requestedUrls = <Uri>[];
        final bff = createBffClient((request) async {
          requestedUrls.add(request.url);
          expect(request.headers['authorization'], 'Bearer firebase-token');
          expect(request.url.path, '/integrations/trumf/transactions');

          final since = request.url.queryParameters['since'];
          const headers = {'content-type': 'application/json; charset=utf-8'};
          if (since == null) {
            return http.Response(
              jsonEncode({
                'cursor': 'cursor-page-2',
                'transactions': [
                  {
                    'externalId': 'kiwi-rcpt-001',
                    'chain': 'Kiwi',
                    'lines': [
                      {
                        'externalId': 'line-milk',
                        'name': 'TINE HELMELK 1L',
                        'quantity': 2,
                        'barcode': '7038010000737',
                      },
                      {
                        'externalId': 'line-pending',
                        'name': 'Helmelk',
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
                    'externalId': 'meny-rcpt-002',
                    'chain': 'Meny',
                    'lines': [
                      {
                        'externalId': 'line-bread',
                        'name': 'Grovbrød',
                        'quantity': 1,
                      },
                      {
                        'externalId': 'line-unknown',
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
            name: 'Tine Helmelk',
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

        expect(written.map((p) => p.name), ['Tine Helmelk', 'Grovbrød']);
        expect(written.first.barcode, '7038010000737');
        expect(written.first.mappedFromProductId, 'cat-milk');
        expect(result.products, hasLength(2));

        // Evaluations preserve multi-banner storeChain and LineItem normalization.
        final milkEval = result.evaluations.firstWhere(
          (e) => e.input.metadata.externalLineId == 'line-milk',
        );
        expect(milkEval.input.metadata.sourceId, 'trumf');
        expect(milkEval.input.metadata.storeChain, 'Kiwi');
        expect(milkEval.inventoryQuantity, 2);
        expect(milkEval.item, isNotNull);

        final breadEval = result.evaluations.firstWhere(
          (e) => e.input.metadata.externalLineId == 'line-bread',
        );
        expect(breadEval.input.metadata.sourceId, 'trumf');
        expect(breadEval.input.metadata.storeChain, 'Meny');
        expect(breadEval.isAccepted, isTrue);

        expect(result.pendingItems, hasLength(1));
        expect(
          result.pendingItems.single.input.metadata.externalLineId,
          'line-pending',
        );
        expect(result.pendingItems.single.input.metadata.storeChain, 'Kiwi');

        expect(result.rejectedItems, hasLength(1));
        expect(
          result.rejectedItems.single.rejectionReason,
          IngestionRejectionReason.lowConfidence,
        );
      },
    );

    test(
      'deduplicates duplicate receipts across pages and repeated syncs',
      () async {
        final bff = createBffClient((request) async {
          final since = request.url.queryParameters['since'];
          const headers = {'content-type': 'application/json; charset=utf-8'};
          if (since == null) {
            return http.Response(
              jsonEncode({
                'cursor': 'page-2',
                'transactions': [
                  {
                    'externalId': 'spar-rcpt-10',
                    'chain': 'Spar',
                    'lines': [
                      {
                        'externalId': 'p-bread',
                        'name': 'Grovbrød',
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
          // Page 2 repeats spar-rcpt-10 and adds joker-rcpt-11.
          return http.Response(
            jsonEncode({
              'transactions': [
                {
                  'externalId': 'spar-rcpt-10',
                  'chain': 'Spar',
                  'lines': [
                    {
                      'externalId': 'p-bread',
                      'name': 'Grovbrød',
                      'quantity': 1,
                    },
                  ],
                },
                {
                  'externalId': 'joker-rcpt-11',
                  'chain': 'Joker',
                  'lines': [
                    {
                      'externalId': 'p-milk',
                      'name': 'Tine Helmelk',
                      'quantity': 1,
                      'barcode': '7038010000737',
                    },
                  ],
                },
              ],
            }),
            200,
            headers: headers,
          );
        });

        final service = createImportService(createAdapter(bff));
        const catalog = [
          CatalogProduct(
            id: 'cat-milk',
            name: 'Tine Helmelk',
            barcode: '7038010000737',
          ),
          CatalogProduct(id: 'cat-bread', name: 'Grovbrød'),
        ];
        final seen = <String>{};
        var writes = 0;

        final first = await service.importTransactions(
          catalog: catalog,
          seenTransactions: seen,
          saveProduct: (product) async {
            writes++;
            return product;
          },
        );

        expect(first.products, hasLength(2));
        expect(first.skippedTransactions, 1);
        expect(writes, 2);
        expect(
          seen,
          containsAll([
            'trumf:spar:spar-rcpt-10',
            'trumf:spar:spar-rcpt-10:p-bread',
            'trumf:joker:joker-rcpt-11',
            'trumf:joker:joker-rcpt-11:p-milk',
          ]),
        );

        // Second sync with the same seenTransactions skips all 3 returned receipt entries.
        final second = await service.importTransactions(
          catalog: catalog,
          seenTransactions: seen,
          saveProduct: (product) async {
            writes++;
            return product;
          },
        );

        expect(second.products, isEmpty);
        expect(second.skippedTransactions, 3);
        expect(writes, 2);
      },
    );

    test(
      'deduplicates identical externalId separately across banners while deduplicating same-banner replays',
      () async {
        final bff = createBffClient((_) async {
          return http.Response(
            jsonEncode({
              'transactions': [
                {
                  'externalId': 'rcpt-42',
                  'chain': 'Kiwi',
                  'lines': [
                    {
                      'externalId': 'line-milk',
                      'name': 'Tine Helmelk',
                      'quantity': 1,
                      'barcode': '7038010000737',
                    },
                  ],
                },
                {
                  'externalId': 'rcpt-42',
                  'chain': 'Meny',
                  'lines': [
                    {
                      'externalId': 'line-bread',
                      'name': 'Grovbrød',
                      'quantity': 1,
                    },
                  ],
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = createImportService(createAdapter(bff));
        const catalog = [
          CatalogProduct(
            id: 'cat-milk',
            name: 'Tine Helmelk',
            barcode: '7038010000737',
          ),
          CatalogProduct(id: 'cat-bread', name: 'Grovbrød'),
        ];
        final seen = <String>{};
        final written = <Product>[];

        final first = await service.importTransactions(
          catalog: catalog,
          seenTransactions: seen,
          saveProduct: (product) async {
            written.add(product);
            return product.copyWith(id: 'doc-${written.length}');
          },
        );

        expect(first.products, hasLength(2));
        expect(first.skippedTransactions, 0);
        expect(written.map((p) => p.name), ['Tine Helmelk', 'Grovbrød']);
        expect(
          seen,
          containsAll([
            'trumf:kiwi:rcpt-42',
            'trumf:kiwi:rcpt-42:line-milk',
            'trumf:meny:rcpt-42',
            'trumf:meny:rcpt-42:line-bread',
          ]),
        );

        // Exact replay of Kiwi + Meny receipts skips both.
        final second = await service.importTransactions(
          catalog: catalog,
          seenTransactions: seen,
          saveProduct: (product) async {
            written.add(product);
            return product;
          },
        );
        expect(second.products, isEmpty);
        expect(second.skippedTransactions, 2);
        expect(written, hasLength(2));
      },
    );

    test(
      'ImportIngestionResult.evaluations preserves enriched shelfLifeDays and inferredCategory',
      () async {
        final bff = createBffClient(
          (_) async => http.Response(
            jsonEncode({
              'transactions': [
                {
                  'externalId': 'kiwi-enrich-1',
                  'chain': 'Kiwi',
                  'lines': [
                    {
                      'externalId': 'line-mystery',
                      'name': 'Mystisk Vare',
                      'quantity': 1,
                      'barcode': '7035620077777',
                    },
                  ],
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          ),
        );

        final provider = _FakeEnrichmentProvider(
          (gtin) async => ProductEnrichmentHint(
            gtin: gtin,
            shelfLifeDays: 10,
            storageTemperature: StorageTemperatureHint.chilled,
            category: 'dairy',
          ),
        );
        final fallback = ProductEnrichmentFallbackService(
          bff,
          const IntegrationAvailabilityEvaluator(),
          logger,
          providerOverride: provider,
        );
        final service = createImportService(
          createAdapter(bff),
          enrichmentFallback: fallback,
        );

        final result = await service.importTransactions(
          saveProduct: (product) async => product.copyWith(id: 'doc-1'),
        );

        expect(result.products, hasLength(1));
        expect(result.evaluations, hasLength(1));
        expect(result.evaluations.single.shelfLifeDays, 10);
        expect(result.evaluations.single.inferredCategory, FoodCategory.dairy);
        expect(result.evaluations.single.item?.inferredShelfLifeDays, 10);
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
      'throws unavailable without calling BFF when receipts capability is quarantined in IntegrationCapabilitiesCache or Remote Config module is disabled',
      () async {
        var httpCalls = 0;
        final bff = createBffClient((request) async {
          if (request.url.path == '/integrations/capabilities') {
            return http.Response(
              jsonEncode({
                'fetchedAt': '2026-12-22T00:00:00Z',
                'stores': {
                  'trumf': {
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

        // Before capabilities are quarantined, listing succeeds.
        await cachedAdapter.listTransactions();
        expect(httpCalls, 1);

        // OAuthController populates the shared DI cache on fetchCapabilities().
        await oauthController.loadCapabilities();
        expect(cache.current, isNotNull);

        await expectLater(
          cachedAdapter.listTransactions(),
          throwsSourceError(SourceErrorKind.unavailable),
        );
        expect(httpCalls, 1);

        // Remote Config kill switch via FeatureModuleResolver blocks without cache.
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

        // Store-wide manual override disabled in cache also blocks.
        final disabledSnapshot = CapabilitiesSnapshot(
          fetchedAt: DateTime.utc(2026, 12, 22),
          stores: {
            'trumf': const StoreCapabilities(
              sourceId: 'trumf',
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
      'connect() throws SourceException(unavailable) instead of AssertionError when TRUMF_* env vars are missing',
      () async {
        addTearDown(() {
          if (dotenv.isInitialized) dotenv.clean();
        });
        final bff = createBffClient((_) async => http.Response('{}', 200));
        final adapter = createAdapter(bff);

        // Uninitialized dotenv (NotInitializedError).
        if (dotenv.isInitialized) dotenv.clean();
        await expectLater(
          adapter.connect(),
          throwsSourceError(SourceErrorKind.unavailable),
        );

        // Initialized dotenv without TRUMF_* keys (AssertionError).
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
                  'externalId': 'kiwi-rcpt-1',
                  'chain': 'Kiwi',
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
                  'externalId': 'kiwi-rcpt-2',
                  'chain': 'Kiwi',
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

  group('Public/private boundary guard', () {
    test(
      'Trumf adapter and BFF client contain no private store endpoints or headers',
      () {
        final adapterSource = File(
          'lib/features/third_party_integration/adapters/trumf_adapter.dart',
        ).readAsStringSync();
        final bffSource = File(
          'lib/features/third_party_integration/clients/integration_bff_client.dart',
        ).readAsStringSync();

        final combined = '$adapterSource\n$bffSource'.toLowerCase();
        expect(combined, isNot(contains('trumf.no')));
        expect(combined, isNot(contains('norgesgruppen')));
        expect(combined, isNot(contains('ocp-apim-subscription-key')));
        expect(combined, isNot(contains('x-api-key')));
        expect(bffSource, contains("'integrations'"));
      },
    );
  });
}
