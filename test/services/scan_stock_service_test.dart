import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_enrichment.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:foodsavr/services/barcode_lookup_queue.dart';
import 'package:foodsavr/services/product_enrichment_fallback_service.dart';
import 'package:foodsavr/services/scan_stock_service.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';

class _MockBffClient extends Mock implements IIntegrationBffClient {}

class _RecordingEnrichmentProvider implements ProductEnrichmentProvider {
  final List<String> queriedGtins = [];

  @override
  String get id => 'recording-bff';

  @override
  Future<ProductEnrichmentHint?> lookupGtin(String gtin) async {
    queriedGtins.add(gtin);
    return ProductEnrichmentHint(gtin: gtin, shelfLifeDays: 10);
  }
}

class _UnavailableLookupCatalogApi extends FakeCatalogApi {
  @override
  Future<CatalogLookupOutcome> lookupBarcode(
    String barcode, {
    OwnerId? ownerId,
  }) async => const CatalogLookupUnavailable();
}

void main() {
  const owner = OwnerId('user-1');

  late _UnavailableLookupCatalogApi catalog;
  late FakeInventoryApi inventory;
  late BarcodeLookupQueue queue;
  late ScanStockService service;

  setUp(() {
    catalog = _UnavailableLookupCatalogApi();
    inventory = FakeInventoryApi();
    queue = BarcodeLookupQueue.memory();
    service = ScanStockService(catalog, inventory, inventory, queue);
  });

  test(
    'offline scan with confirmed expiry adds only the dated entry without doubling stock',
    () async {
      final expiry = DateTime.utc(2026, 12, 31);

      final outcome = await service.addByBarcode(
        ownerId: owner,
        barcode: '7035620012345',
        quantity: 2,
        confirmedExpiry: expiry,
        locationId: 'inv-1',
      );

      expect(outcome, isA<ScanStockQueuedOffline>());
      final entries = await inventory.listEntries(owner);
      expect(entries, hasLength(1));
      expect(entries.single.quantity, 2);
      expect(entries.single.expiryDate, expiry);
      expect(entries.single.locationId, 'inv-1');
      expect(queue.entries, hasLength(1));
    },
  );

  test(
    'offline scan without confirmed expiry adds a single undated entry',
    () async {
      final outcome = await service.addByBarcode(
        ownerId: owner,
        barcode: '7035620012345',
        quantity: 3,
      );

      expect(outcome, isA<ScanStockQueuedOffline>());
      final entries = await inventory.listEntries(owner);
      expect(entries, hasLength(1));
      expect(entries.single.quantity, 3);
      expect(entries.single.expiryDate, isNull);
      expect(queue.entries, hasLength(1));
    },
  );

  test('a resolved scan stays undated while expiry tracking is off', () async {
    final found = FakeCatalogApi();
    found.personal['user-1'] = {
      'milk': const CatalogEntry(
        id: 'milk',
        ownerId: owner,
        name: 'Milk',
        barcode: '7035620012345',
        category: 'dairy',
        defaultShelfLifeDays: 10,
      ),
    };
    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    addTearDown(preferences.dispose);
    final modules = bundledResolver(
      preferences,
      off: {'module_expiry_tracking'},
    );
    addTearDown(modules.dispose);
    final gated = ScanStockService(
      found,
      inventory,
      inventory,
      queue,
      modules: modules,
    );

    final outcome = await gated.addByBarcode(
      ownerId: owner,
      barcode: '7035620012345',
      confirmedExpiry: DateTime.utc(2026, 12, 31),
    );

    expect(outcome, isA<ScanStockAdded>());
    final entries = await inventory.listEntries(owner);
    expect(entries, hasLength(1));
    expect(entries.single.expiryDate, isNull);
  });

  test(
    'offline scan with confirmed expiry stays undated while expiry tracking is off',
    () async {
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final modules = bundledResolver(
        preferences,
        off: {'module_expiry_tracking'},
      );
      addTearDown(modules.dispose);
      final gated = ScanStockService(
        catalog,
        inventory,
        inventory,
        queue,
        modules: modules,
      );

      final outcome = await gated.addByBarcode(
        ownerId: owner,
        barcode: '7035620012345',
        quantity: 2,
        confirmedExpiry: DateTime.utc(2026, 12, 31),
      );

      expect(outcome, isA<ScanStockQueuedOffline>());
      final entries = await inventory.listEntries(owner);
      expect(entries, hasLength(1));
      expect(entries.single.expiryDate, isNull);
    },
  );

  test(
    'estimatedExpiryDays skips BFF enrichment for store-local variable-weight barcodes',
    () async {
      final bffClient = _MockBffClient();
      when(() => bffClient.isConfigured).thenReturn(true);
      final provider = _RecordingEnrichmentProvider();
      final fallback = ProductEnrichmentFallbackService(
        bffClient,
        const IntegrationAvailabilityEvaluator(),
        Logger(level: Level.off),
        providerOverride: provider,
      );
      final scan = ScanStockService(
        catalog,
        inventory,
        inventory,
        queue,
        enrichmentFallback: fallback,
      );
      final now = DateTime.utc(2026, 12, 22, 10);

      for (final storeBarcode in ['2012345678901', ' 2912345678901 ']) {
        final days = await scan.estimatedExpiryDays(
          ownerId: owner,
          entry: CatalogEntry(
            id: 'store-weighted-$storeBarcode',
            ownerId: owner,
            name: 'Mystisk Vektvare',
            barcode: storeBarcode,
          ),
          at: now,
        );
        expect(days, isNull);
      }
      expect(provider.queriedGtins, isEmpty);

      final normalDays = await scan.estimatedExpiryDays(
        ownerId: owner,
        entry: const CatalogEntry(
          id: 'normal-gtin',
          ownerId: owner,
          name: 'Mystisk Vare',
          barcode: '7035620099999',
        ),
        at: now,
      );
      expect(normalDays, (days: 10, fromHistory: false));
      expect(provider.queriedGtins, ['7035620099999']);
    },
  );
}
