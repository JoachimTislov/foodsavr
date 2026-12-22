import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/product_enrichment.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_capabilities_cache.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/barcode_lookup_queue.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/product_enrichment_fallback_service.dart';
import 'package:foodsavr/services/scan_stock_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';

class _MockBffClient extends Mock implements IIntegrationBffClient {}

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

class _FakeTrumfSource implements SourceAdapter {
  _FakeTrumfSource(this.pages);

  final List<TransactionPage> pages;
  var _index = 0;

  @override
  String get id => 'trumf';

  @override
  String get displayName => 'Trumf';

  @override
  String get logoPath => 'assets/logos/trumf.svg';

  @override
  Set<SourceCapability> get capabilities => const {
    SourceCapability.purchaseHistory,
  };

  @override
  Future<Connection?> connection() async => null;

  @override
  bool get usesWebView => true;

  @override
  Future<void> connect() async {}

  @override
  void cancelConnect() {}

  @override
  Future<void> disconnect({String? account}) async {}

  @override
  Future<TransactionPage> listTransactions({String? since}) async {
    if (_index >= pages.length) return const TransactionPage([]);
    return pages[_index++];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const owner = OwnerId('owner-1');
  final logger = Logger(level: Level.off);
  final now = DateTime.utc(2026, 12, 22, 10);

  late _MockBffClient bffClient;
  late FakeCatalogApi catalog;
  late FakeInventoryApi inventory;
  late BarcodeLookupQueue queue;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    bffClient = _MockBffClient();
    when(() => bffClient.isConfigured).thenReturn(true);
    catalog = FakeCatalogApi();
    inventory = FakeInventoryApi();
    queue = BarcodeLookupQueue.memory();
  });

  ProductEnrichmentFallbackService createFallback(
    _FakeEnrichmentProvider? provider,
  ) => ProductEnrichmentFallbackService(
    bffClient,
    const IntegrationAvailabilityEvaluator(),
    logger,
    providerOverride: provider,
  );

  group('inferDaysFromHint', () {
    test(
      'prefers explicit positive shelfLifeDays over temperature and category',
      () {
        expect(
          ProductEnrichmentFallbackService.inferDaysFromHint(
            const ProductEnrichmentHint(
              gtin: '7038010000737',
              shelfLifeDays: 12,
              storageTemperature: StorageTemperatureHint.frozen,
              category: 'dairy',
            ),
          ),
          12,
        );
      },
    );

    test('derives conservative defaults from storage temperature', () {
      expect(
        ProductEnrichmentFallbackService.inferDaysFromHint(
          const ProductEnrichmentHint(
            gtin: '1',
            storageTemperature: StorageTemperatureHint.frozen,
          ),
        ),
        180,
      );
      expect(
        ProductEnrichmentFallbackService.inferDaysFromHint(
          const ProductEnrichmentHint(
            gtin: '2',
            storageTemperature: StorageTemperatureHint.chilled,
          ),
        ),
        7,
      );
      expect(
        ProductEnrichmentFallbackService.inferDaysFromHint(
          const ProductEnrichmentHint(
            gtin: '3',
            storageTemperature: StorageTemperatureHint.ambient,
          ),
        ),
        90,
      );
    });

    test(
      'falls back to ShelfLifeInferer on category when days and temperature are absent',
      () {
        expect(
          ProductEnrichmentFallbackService.inferDaysFromHint(
            const ProductEnrichmentHint(gtin: '4', category: 'meat'),
          ),
          4,
        );
        expect(
          ProductEnrichmentFallbackService.inferDaysFromHint(
            const ProductEnrichmentHint(gtin: '5', category: 'fish'),
          ),
          2,
        );
        expect(
          ProductEnrichmentFallbackService.inferDaysFromHint(
            const ProductEnrichmentHint(gtin: '6'),
          ),
          isNull,
        );
      },
    );
  });

  group('Open and local sources win first', () {
    test(
      'lookupIfNeeded returns null without querying BFF when hasOpenOrLocalHint is true',
      () async {
        final provider = _FakeEnrichmentProvider(
          (_) async => const ProductEnrichmentHint(
            gtin: '7038010000737',
            shelfLifeDays: 10,
          ),
        );
        final fallback = createFallback(provider);

        final result = await fallback.lookupIfNeeded(
          barcode: '7038010000737',
          hasOpenOrLocalHint: true,
        );

        expect(result, isNull);
        expect(provider.queriedGtins, isEmpty);
      },
    );

    test(
      'ScanStockService never calls BFF when owner ObservedShelfLife exists',
      () async {
        final provider = _FakeEnrichmentProvider(
          (_) async =>
              fail('BFF must not be called when observed samples exist'),
        );
        final scan = ScanStockService(
          catalog,
          inventory,
          inventory,
          queue,
          enrichmentFallback: createFallback(provider),
        );
        const entry = CatalogEntry(
          id: 'mystery-item',
          ownerId: owner,
          name: 'Specialty Item',
          barcode: '7035620099999',
        );
        await inventory.addEntry(
          owner,
          product: entry.toSnapshot(),
          quantity: 1,
          operationId: const OperationId('op-1'),
          registeredAt: DateTime.utc(2026, 12, 1),
          expiryDate: DateTime.utc(2026, 12, 15),
          estimated: false,
        );

        final estimate = await scan.estimatedExpiryDays(
          ownerId: owner,
          entry: entry,
          at: now,
        );

        expect(estimate, (days: 14, fromHistory: true));
        expect(provider.queriedGtins, isEmpty);
      },
    );

    test(
      'ScanStockService never calls BFF when defaultShelfLifeDays exists',
      () async {
        final provider = _FakeEnrichmentProvider(
          (_) async =>
              fail('BFF must not be called when defaultShelfLifeDays exists'),
        );
        final scan = ScanStockService(
          catalog,
          inventory,
          inventory,
          queue,
          enrichmentFallback: createFallback(provider),
        );
        const entry = CatalogEntry(
          id: 'item-default',
          ownerId: owner,
          name: 'Unclassified Snack',
          barcode: '7035620099999',
          defaultShelfLifeDays: 21,
        );

        final estimate = await scan.estimatedExpiryDays(
          ownerId: owner,
          entry: entry,
          at: now,
        );

        expect(estimate, (days: 21, fromHistory: true));
        expect(provider.queriedGtins, isEmpty);
      },
    );

    test(
      'ScanStockService never calls BFF when Open Food Facts tags or name rules yield an estimate',
      () async {
        final provider = _FakeEnrichmentProvider(
          (_) async =>
              fail('BFF must not be called when OFF tags or rules match'),
        );
        final scan = ScanStockService(
          catalog,
          inventory,
          inventory,
          queue,
          enrichmentFallback: createFallback(provider),
        );

        const offTagged = CatalogEntry(
          id: 'off-yogurt',
          ownerId: owner,
          name: 'Mystisk Vare',
          barcode: '7035620099999',
          tags: ['en:yogurts'],
        );
        const nameMatched = CatalogEntry(
          id: 'named-milk',
          ownerId: owner,
          name: 'Tine Helmelk 1L',
          barcode: '7038010000737',
        );

        expect(
          await scan.estimatedExpiryDays(
            ownerId: owner,
            entry: offTagged,
            at: now,
          ),
          (days: 14, fromHistory: false),
        );
        expect(
          await scan.estimatedExpiryDays(
            ownerId: owner,
            entry: nameMatched,
            at: now,
          ),
          (days: 7, fromHistory: false),
        );
        expect(provider.queriedGtins, isEmpty);
      },
    );
  });

  group('BFF fallback when open/local sources lack hints', () {
    test(
      'ScanStockService queries fallback and returns estimated days when local estimate is null',
      () async {
        final provider = _FakeEnrichmentProvider(
          (gtin) async => ProductEnrichmentHint(
            gtin: gtin,
            shelfLifeDays: 10,
            storageTemperature: StorageTemperatureHint.chilled,
          ),
        );
        final scan = ScanStockService(
          catalog,
          inventory,
          inventory,
          queue,
          enrichmentFallback: createFallback(provider),
        );

        const unknownNameEntry = CatalogEntry(
          id: 'item-xyz',
          ownerId: owner,
          name: 'Ferske Vårruller',
          barcode: '7035620099999',
        );

        final estimate = await scan.estimatedExpiryDays(
          ownerId: owner,
          entry: unknownNameEntry,
          at: now,
        );

        expect(estimate, (days: 10, fromHistory: false));
        expect(provider.queriedGtins, ['7035620099999']);
      },
    );

    test(
      'ScanStockService.addByBarcode writes dated entry using storage-temperature fallback',
      () async {
        final provider = _FakeEnrichmentProvider(
          (gtin) async => ProductEnrichmentHint(
            gtin: gtin,
            storageTemperature: StorageTemperatureHint.frozen,
          ),
        );
        catalog.personal[owner.value] = {
          'item-frozen': const CatalogEntry(
            id: 'item-frozen',
            ownerId: owner,
            name: 'Vårruller',
            barcode: '7035620088888',
          ),
        };
        final scan = ScanStockService(
          catalog,
          inventory,
          inventory,
          queue,
          enrichmentFallback: createFallback(provider),
        );

        final outcome = await scan.addByBarcode(
          ownerId: owner,
          barcode: '7035620088888',
        );

        expect(outcome, isA<ScanStockAdded>());
        expect((outcome as ScanStockAdded).estimatedDays, 180);
        expect(provider.queriedGtins, ['7035620088888']);
      },
    );

    test(
      'ImportService enriches imported Trumf lines lacking local shelf-life hints',
      () async {
        final auth = _MockAuthService();
        when(() => auth.getUserId()).thenReturn('user-1');
        final provider = _FakeEnrichmentProvider(
          (gtin) async => ProductEnrichmentHint(
            gtin: gtin,
            shelfLifeDays: 10,
            storageTemperature: StorageTemperatureHint.chilled,
            category: 'dairy',
          ),
        );
        final storage = SecureStorage(const FlutterSecureStorage());
        final service = ImportService(
          auth,
          logger,
          storage,
          http.Client(),
          sources: SourceAdapterRegistry([
            _FakeTrumfSource([
              const TransactionPage([
                RawTransaction(
                  externalId: 'kiwi-1',
                  chain: 'Kiwi',
                  lines: [
                    RawTransactionLine(
                      externalId: 'line-1',
                      name: 'Mystisk Vare',
                      barcode: '7035620077777',
                    ),
                  ],
                ),
              ]),
            ]),
          ]),
          enrichmentFallback: createFallback(provider),
        );

        final saved = <Product>[];
        final result = await service.importTransactions(
          saveProduct: (product) async {
            saved.add(product);
            return product.copyWith(id: 'doc-1');
          },
        );

        expect(result.products, hasLength(1));
        expect(saved.single.category, 'dairy');
        expect(provider.queriedGtins, ['7035620077777']);
      },
    );
  });

  group('Silent degradation', () {
    test(
      'returns null without calling BFF when default BFF is unconfigured',
      () async {
        when(() => bffClient.isConfigured).thenReturn(false);
        when(
          () => bffClient.lookupProductEnrichment(any()),
        ).thenAnswer((_) async => fail('must not call unconfigured BFF'));
        final fallback = ProductEnrichmentFallbackService(
          bffClient,
          const IntegrationAvailabilityEvaluator(),
          logger,
        );

        expect(
          await fallback.lookupIfNeeded(
            barcode: '7035620099999',
            hasOpenOrLocalHint: false,
          ),
          isNull,
        );
        verifyNever(() => bffClient.lookupProductEnrichment(any()));
      },
    );

    test(
      'returns null without calling BFF when productEnrichment is quarantined or disabled',
      () async {
        final provider = _FakeEnrichmentProvider(
          (_) async => fail('must not query quarantined enrichment capability'),
        );
        final fallback = createFallback(provider);

        final quarantined = CapabilitiesSnapshot(
          fetchedAt: now,
          stores: {
            'trumf': const StoreCapabilities(
              sourceId: 'trumf',
              capabilities: {
                IntegrationCapabilityKey.productEnrichment: CapabilityState(
                  availability: CapabilityAvailability.quarantined,
                  reason: CapabilityReason.probeFailure,
                ),
              },
            ),
          },
        );

        expect(
          await fallback.lookupIfNeeded(
            barcode: '7035620099999',
            hasOpenOrLocalHint: false,
            capabilities: quarantined,
          ),
          isNull,
        );
        expect(
          await fallback.lookupIfNeeded(
            barcode: '7035620099999',
            hasOpenOrLocalHint: false,
            isRemoteConfigModuleEnabled: false,
          ),
          isNull,
        );
        expect(provider.queriedGtins, isEmpty);
      },
    );

    test(
      'degrades silently to null on null response or thrown exception',
      () async {
        final nullFallback = createFallback(
          _FakeEnrichmentProvider((_) async => null),
        );
        expect(
          await nullFallback.lookupIfNeeded(
            barcode: '7035620099999',
            hasOpenOrLocalHint: false,
          ),
          isNull,
        );

        final throwingFallback = createFallback(
          _FakeEnrichmentProvider(
            (_) async => throw Exception('network error'),
          ),
        );
        final scan = ScanStockService(
          catalog,
          inventory,
          inventory,
          queue,
          enrichmentFallback: throwingFallback,
        );
        expect(
          await scan.estimatedExpiryDays(
            ownerId: owner,
            entry: const CatalogEntry(
              id: 'x',
              ownerId: owner,
              name: 'Mystisk Vare',
              barcode: '7035620099999',
            ),
            at: now,
          ),
          isNull,
        );
      },
    );

    test(
      'reads injected IntegrationCapabilitiesCache and FeatureModuleResolver when explicit args are omitted',
      () async {
        FeatureModuleResolver createStoreSyncResolver({
          required bool remoteEnabled,
        }) {
          final preferences = signedInPreferences(
            InMemoryPreferencesRepository(),
          );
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

        final provider = _FakeEnrichmentProvider(
          (gtin) async => ProductEnrichmentHint(gtin: gtin, shelfLifeDays: 11),
        );
        final cache = IntegrationCapabilitiesCache();
        final disabledResolver = createStoreSyncResolver(remoteEnabled: false);
        final gatedFallback = ProductEnrichmentFallbackService(
          bffClient,
          const IntegrationAvailabilityEvaluator(),
          logger,
          capabilitiesCache: cache,
          modules: disabledResolver,
          providerOverride: provider,
        );

        // Disabled Remote Config module prevents BFF call even without explicit flag.
        expect(
          await gatedFallback.lookupIfNeeded(
            barcode: '7035620099999',
            hasOpenOrLocalHint: false,
          ),
          isNull,
        );
        expect(provider.queriedGtins, isEmpty);

        // Explicit caller override wins over injected disabled module.
        final overrideResult = await gatedFallback.lookupIfNeeded(
          barcode: '7035620099999',
          hasOpenOrLocalHint: false,
          isRemoteConfigModuleEnabled: true,
        );
        expect(overrideResult?.shelfLifeDays, 11);
        expect(provider.queriedGtins, ['7035620099999']);

        // Quarantined snapshot in cache suppresses BFF call when capabilities arg is omitted.
        final enabledResolver = createStoreSyncResolver(remoteEnabled: true);
        final cachedFallback = ProductEnrichmentFallbackService(
          bffClient,
          const IntegrationAvailabilityEvaluator(),
          logger,
          capabilitiesCache: cache,
          modules: enabledResolver,
          providerOverride: provider,
        );
        cache.update(
          CapabilitiesSnapshot(
            fetchedAt: now,
            stores: const {
              'trumf': StoreCapabilities(
                sourceId: 'trumf',
                capabilities: {
                  IntegrationCapabilityKey.productEnrichment: CapabilityState(
                    availability: CapabilityAvailability.quarantined,
                    reason: CapabilityReason.probeFailure,
                  ),
                },
              ),
            },
          ),
        );

        expect(
          await cachedFallback.lookupIfNeeded(
            barcode: '7035620088888',
            hasOpenOrLocalHint: false,
          ),
          isNull,
        );
        expect(provider.queriedGtins, ['7035620099999']);

        // Clearing or updating the cache to enabled allows enrichment again.
        cache.update(
          CapabilitiesSnapshot(
            fetchedAt: now,
            stores: const {
              'trumf': StoreCapabilities(
                sourceId: 'trumf',
                capabilities: {
                  IntegrationCapabilityKey.productEnrichment: CapabilityState(
                    availability: CapabilityAvailability.enabled,
                  ),
                },
              ),
            },
          ),
        );
        final recovered = await cachedFallback.lookupIfNeeded(
          barcode: '7035620088888',
          hasOpenOrLocalHint: false,
        );
        expect(recovered?.shelfLifeDays, 11);
        expect(provider.queriedGtins, ['7035620099999', '7035620088888']);
      },
    );
  });
}
