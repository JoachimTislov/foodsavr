import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/batch_expiry_controller.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';

import '../support/add_product_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AddProductHarness harness;
  late BatchExpiryController controller;
  const owner = OwnerId('user');
  final scanned = DateTime(2027, 1, 1);

  CatalogueEntry registration(
    String id,
    String name,
    String barcode, {
    String? category,
    int? defaultShelfLifeDays,
  }) => CatalogueEntry(
    id: id,
    ownerId: owner,
    name: name,
    barcode: barcode,
    category: category,
    defaultShelfLifeDays: defaultShelfLifeDays,
  );

  setUp(() async {
    harness = AddProductHarness();
    await harness.register();
    controller = BatchExpiryController(
      catalogue: getIt<CatalogueApi>(),
      inventory: getIt<InventoryEntryApi>(),
      preferences: getIt<CollectionPreferencesController>(),
      auth: getIt(),
    );
    addTearDown(controller.dispose);
  });

  void seedRegistration(CatalogueEntry entry) {
    harness.catalogue.personal.putIfAbsent('user', () => {})[entry.id] = entry;
  }

  Future<void> seedStock(
    CatalogueEntry entry, {
    DateTime? expiryDate,
    bool estimated = false,
    DateTime? registeredAt,
    int quantity = 1,
  }) => harness.inventory.addEntry(
    owner,
    product: entry.toSnapshot(),
    quantity: quantity,
    operationId: OperationId('seed-${entry.id}-${expiryDate ?? 'x'}'),
    expiryDate: expiryDate,
    estimated: estimated,
    registeredAt: registeredAt,
  );

  test(
    'a GS1 scan selects the own registration and saves the printed expiry',
    () async {
      final milk = registration('milk', 'Milk', '7038010000065');
      seedRegistration(milk);
      await seedStock(milk);
      await controller.load();

      await controller.handleScan(']Q3010703801000006517271231', 'en');
      expect(controller.selected?.id, milk.id);
      expect(controller.date, DateTime(2027, 12, 31));
      await controller.save();

      final entries = await harness.inventory.listEntries(owner);
      final saved = entries.where((e) => e.expiryDate != null).single;
      expect(saved.expiryDate, DateTime.utc(2027, 12, 31));
      expect(saved.estimated, isFalse);
      expect(saved.registeredAt, isNotNull);
    },
  );

  test('an undated scan clears the previous product expiry', () async {
    final milk = registration('milk', 'Milk', '7038010000065');
    final yogurt = registration('yogurt', 'Yogurt', '4006381333931');
    seedRegistration(milk);
    seedRegistration(yogurt);
    await seedStock(milk);
    await seedStock(yogurt);
    await controller.load();

    await controller.handleScan(']Q3010703801000006517271231', 'en');
    expect(controller.date, DateTime(2027, 12, 31));

    await controller.handleScan(yogurt.barcode!, 'en');

    expect(controller.selected?.id, yogurt.id);
    expect(controller.date, isNull);
    expect(controller.canSave, isFalse);
  });

  test('estimates from the registration a depleted batch taught', () async {
    // The owner confirmed a six-day shelf life once; the learning survives
    // the depleted batch on the registration itself.
    final milk = registration(
      'milk',
      'Milk',
      '7038010000065',
      defaultShelfLifeDays: 6,
    );
    seedRegistration(milk);
    await controller.load();

    await controller.handleScan(milk.barcode!, 'en');

    expect(controller.estimate(scannedAt: scanned), isTrue);
    expect(controller.estimateBasis, ExpiryEstimateBasis.history);
    expect(controller.date, DateTime(2027, 1, 7));
  });

  for (final history in [true, false]) {
    test(
      'saves scan-time estimate with confirmed history = $history',
      () async {
        final milk = registration(
          'milk',
          'Milk',
          '7038010000065',
          category: 'dairy',
        );
        seedRegistration(milk);
        if (history) {
          for (final days in [4, 8]) {
            await seedStock(
              milk,
              expiryDate: DateTime(2026, 1, 1 + days),
              registeredAt: DateTime.utc(2026, 1, 1),
            );
          }
        }
        await seedStock(
          milk,
          expiryDate: DateTime(2026, 3, 1),
          estimated: true,
          registeredAt: DateTime(2026, 1, 1),
        );
        await controller.load();

        controller.select(
          harness.catalogue.personal['user']!.values
              .where((entry) => entry.id == milk.id)
              .single,
        );
        expect(controller.estimate(scannedAt: scanned), isTrue);
        expect(
          controller.estimateBasis,
          history ? ExpiryEstimateBasis.history : ExpiryEstimateBasis.typical,
        );
        await controller.save();

        final entries = await harness.inventory.listEntries(owner);
        final saved = entries
            .where((e) => e.registeredAt == scanned.toUtc())
            .single;
        expect(saved.expiryDate, DateTime.utc(2027, 1, history ? 7 : 11));
        expect(saved.registeredAt, scanned.toUtc());
        expect(saved.estimated, isTrue);
      },
    );
  }
}
