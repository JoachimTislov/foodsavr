import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:logger/logger.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/fake_product_repository.dart';

void main() {
  const milk = Product(
    id: 'p1',
    name: 'Milk',
    description: '',
    userId: 'user-1',
    barcode: '0000000999001',
  );

  ProductService serviceFor(
    FakeProductRepository repository,
    FakeInventoryApi inventory,
  ) => ProductService(
    repository,
    ProductModelValidator(),
    Logger(level: Level.off),
    inventory: inventory,
    entries: inventory,
  );

  test('addExpiry stores batches and leaves the product document', () async {
    final repository = FakeProductRepository([milk]);
    final inventory = FakeInventoryApi();
    final service = serviceFor(repository, inventory);

    final date = DateTime(2027, 3, 4);
    await service.addExpiry('p1', date, quantity: 2);
    await service.addExpiry('p1', date);

    expect(repository.updated, isEmpty);
    final entries = await inventory.listEntries(const OwnerId('user-1'));
    expect(entries, hasLength(2));
    expect(entries.fold<int>(0, (sum, entry) => sum + entry.quantity), 3);
    expect(
      (await service.getProducts(
        'user-1',
      )).single.toJson().containsKey('expiries'),
      isFalse,
    );
  });

  test('addExpiry stays undated while expiry tracking is off', () async {
    final repository = FakeProductRepository([milk]);
    final inventory = FakeInventoryApi();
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
      inventory: inventory,
      entries: inventory,
      modules: modules,
    );

    await service.addExpiry('p1', DateTime(2027, 3, 4), quantity: 2);

    final entries = await inventory.listEntries(const OwnerId('user-1'));
    expect(entries, hasLength(1));
    expect(entries.single.quantity, 2);
    expect(entries.single.expiryDate, isNull);
  });

  test(
    'confirmExpiry leaves the estimate while expiry tracking is off',
    () async {
      final repository = FakeProductRepository([milk]);
      final inventory = FakeInventoryApi();
      final registered = DateTime(2026, 12, 10);
      final estimateDate = DateTime(2027, 1, 15);
      await inventory.addEntry(
        const OwnerId('user-1'),
        product: milk.snapshot,
        quantity: 2,
        operationId: const OperationId('estimate'),
        expiryDate: estimateDate,
        estimated: true,
        registeredAt: registered,
      );
      final entry = (await inventory.listEntries(
        const OwnerId('user-1'),
      )).single;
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
        inventory: inventory,
        entries: inventory,
        modules: modules,
      );

      await service.confirmExpiry(
        'p1',
        ExpiryEntry(
          quantity: 2,
          estimated: true,
          expirationDate: entry.expiryDate!,
          registeredAt: registered,
          inventoryEntryId: entry.id.value,
        ),
        DateTime(2027, 1, 20),
      );

      final confirmed = (await inventory.listEntries(
        const OwnerId('user-1'),
      )).single;
      expect(confirmed.estimated, isTrue);
      expect(confirmed.expiryDate, entry.expiryDate);
    },
  );

  test('addExpiry rejects a quantity that is not positive', () async {
    final repository = FakeProductRepository([milk]);
    final inventory = FakeInventoryApi();

    expect(
      serviceFor(
        repository,
        inventory,
      ).addExpiry('p1', DateTime(2027), quantity: 0),
      throwsArgumentError,
    );
    expect(repository.updated, isEmpty);
  });
}
