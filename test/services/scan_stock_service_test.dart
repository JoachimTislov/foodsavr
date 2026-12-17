import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/services/barcode_lookup_queue.dart';
import 'package:foodsavr/services/scan_stock_service.dart';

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
}
