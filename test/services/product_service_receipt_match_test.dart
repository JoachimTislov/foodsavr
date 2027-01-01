import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/models/inventory_command.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:logger/logger.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/fake_product_repository.dart';

void main() {
  final date = DateTime(2027, 1, 15);
  final registered = DateTime(2026, 12, 10);
  const owner = OwnerId('user-1');
  const product = Product(
    id: 'line',
    name: 'Milk',
    description: '',
    userId: 'user-1',
  );

  Future<
    (
      ProductService,
      FakeProductRepository,
      SessionReceiptLineTracker,
      FakeInventoryApi,
    )
  >
  serviceFor({int units = 3}) async {
    final repository = FakeProductRepository([product]);
    final tracker = SessionReceiptLineTracker()
      ..track(
        productId: product.id,
        lineName: 'MELK',
        units: units,
        chain: 'Rema 1000',
      );
    final inventory = FakeInventoryApi();
    await inventory.addEntry(
      owner,
      product: product.snapshot,
      quantity: units,
      operationId: const OperationId('seed'),
      expiryDate: date,
      estimated: true,
      registeredAt: registered,
    );
    final service = ProductService(
      repository,
      ProductModelValidator(),
      Logger(level: Level.off),
      receiptLines: tracker,
      inventory: inventory,
      entries: inventory,
    );
    return (service, repository, tracker, inventory);
  }

  test(
    'matching consumes open units and writes the barcode on the product',
    () async {
      final (service, repository, tracker, inventory) = await serviceFor();

      final first = await service.matchReceiptLine(
        product,
        '7038010000065',
        date,
        estimated: false,
        quantity: 1,
        registeredAt: DateTime(2026, 12, 11),
      );

      expect(tracker.openUnitsFor(product.id), 2);
      expect(first.barcode, '7038010000065');
      expect(repository.products.single.barcode, '7038010000065');
      expect(
        repository.products.single.toJson().containsKey('expiries'),
        isFalse,
      );
      final matched = (await inventory.listEntries(
        owner,
      )).where((entry) => entry.product.barcode == '7038010000065');
      expect(matched.single.quantity, 1);
      expect(matched.single.estimated, isFalse);

      await service.matchReceiptLine(
        repository.products.single,
        '7038010000065',
        date,
        estimated: false,
        quantity: 2,
        registeredAt: DateTime(2026, 12, 12),
      );

      expect(tracker.openUnitsFor(product.id), 0);
      await expectLater(
        service.matchReceiptLine(
          repository.products.single,
          '7038010000065',
          date,
          estimated: false,
          quantity: 1,
          registeredAt: DateTime(2026, 12, 13),
        ),
        throwsA(isA<ReceiptLineChanged>()),
      );
    },
  );

  test('matching stays undated while expiry tracking is off', () async {
    final repository = FakeProductRepository([product]);
    final tracker = SessionReceiptLineTracker()
      ..track(
        productId: product.id,
        lineName: 'MELK',
        units: 3,
        chain: 'Rema 1000',
      );
    final inventory = FakeInventoryApi();
    await inventory.addEntry(
      owner,
      product: product.snapshot,
      quantity: 3,
      operationId: const OperationId('seed'),
      expiryDate: date,
      estimated: true,
      registeredAt: registered,
    );
    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    addTearDown(preferences.dispose);
    final modules = bundledResolver(
      preferences,
      off: {'module_expiry_tracking'},
    );
    addTearDown(modules.dispose);
    final service = ProductService(
      repository,
      ProductModelValidator(),
      Logger(level: Level.off),
      receiptLines: tracker,
      inventory: inventory,
      entries: inventory,
      modules: modules,
    );

    await service.matchReceiptLine(
      product,
      '7038010000065',
      date,
      estimated: false,
      quantity: 1,
      registeredAt: DateTime(2026, 12, 11),
    );

    final matched = (await inventory.listEntries(
      owner,
    )).where((entry) => entry.product.barcode == '7038010000065');
    expect(matched.single.quantity, 1);
    expect(matched.single.expiryDate, isNull);
  });

  test('confirming an estimated batch leaves the receipt line open', () async {
    final (service, _, tracker, inventory) = await serviceFor(units: 1);
    final entry = (await inventory.listEntries(owner)).single;
    final confirmedDate = DateTime(2027, 1, 20);

    await service.confirmExpiry(
      product.id,
      ExpiryEntry(
        quantity: entry.quantity,
        expirationDate: entry.expiryDate!,
        estimated: true,
        registeredAt: registered,
        inventoryEntryId: entry.id.value,
      ),
      confirmedDate,
    );

    final confirmed = (await inventory.listEntries(owner)).single;
    expect(confirmed.estimated, isFalse);
    expect(
      confirmed.expiryDate,
      DateTime.utc(confirmedDate.year, confirmedDate.month, confirmedDate.day),
    );
    expect(confirmed.registeredAt!.isAtSameMomentAs(registered), isTrue);
    expect(tracker.openUnitsFor(product.id), 1);
  });

  test('takeStock consumes unmatched units and undo restores them', () async {
    final (service, _, tracker, inventory) = await serviceFor();

    final taken = await service.takeStock(
      product.id,
      type: InventoryCommandType.consumed,
      quantity: 1,
    );

    expect(taken.unmatchedUnits, 1);
    expect(taken.units, 1);
    expect(taken.commands, isEmpty);
    expect(tracker.openUnitsFor(product.id), 2);

    await service.undoStockCommand(taken);

    expect(tracker.openUnitsFor(product.id), 3);
    final units = (await inventory.listEntries(
      owner,
    )).fold<int>(0, (sum, entry) => sum + entry.quantity);
    expect(units, 3);
  });
}
