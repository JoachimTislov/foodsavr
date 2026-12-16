import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_outcome.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/services/owned_stock.dart';

void main() {
  const owner = OwnerId('user');
  const milk = ProductSnapshot(productId: ProductId('milk'), name: 'Milk');

  test('a scanned batch is stock even without a product document', () async {
    final inventory = FakeInventoryApi();
    await inventory.addEntry(
      owner,
      product: milk,
      quantity: 2,
      operationId: const OperationId('undated'),
    );
    await inventory.addEntry(
      owner,
      product: milk,
      quantity: 1,
      operationId: const OperationId('dated'),
      expiryDate: DateTime.utc(2027, 3, 1),
      estimated: true,
    );

    final products = await OwnedStock(inventory).list(owner.value);

    expect(products, hasLength(1));
    expect(products.single.id, 'milk');
    expect(products.single.nonExpiringQuantity, 2);
    expect(products.single.expiries.single.quantity, 1);
    expect(products.single.expiries.single.estimated, isTrue);
    expect(
      products.single.expiries.single.expirationDate,
      DateTime.utc(2027, 3, 1),
    );
  });

  test('a collection lists entries stored there', () async {
    final inventory = FakeInventoryApi();
    await inventory.addEntry(
      owner,
      product: milk,
      quantity: 1,
      operationId: const OperationId('fridge'),
      locationId: 'fridge',
    );
    await inventory.addEntry(
      owner,
      product: const ProductSnapshot(
        productId: ProductId('bread'),
        name: 'Bread',
      ),
      quantity: 1,
      operationId: const OperationId('pantry'),
      locationId: 'pantry',
    );

    final held = await OwnedStock(inventory).heldIn(
      const Collection(
        id: 'fridge',
        name: 'Fridge',
        productIds: [],
        userId: 'user',
      ),
    );

    expect(held.map((product) => product.id), ['milk']);
  });

  test(
    'a removed product stays hidden when a later read still returns it',
    () async {
      final inventory = _StickyInventory();
      final stock = OwnedStock(inventory);
      await stock.list('user');

      await stock.remove('user', 'milk');

      expect(stock.peek('user'), isEmpty);
      expect(await stock.list('user', forceRefresh: true), isEmpty);
      expect(stock.isRemoved('milk'), isTrue);
    },
  );

  test('deleting a missing product does not throw', () async {
    final stock = OwnedStock(FakeInventoryApi());

    await stock.remove('user', 'gone');

    expect(stock.isRemoved('gone'), isTrue);
  });

  test(
    'a product depleted to 0 stays visible as out-of-stock on reload without active expiry rows (#336)',
    () async {
      final inventory = FakeInventoryApi();
      final expired = DateTime.utc(2020, 1, 1);
      final entry = await inventory.addEntry(
        owner,
        product: milk,
        quantity: 1,
        operationId: const OperationId('seed-milk'),
        expiryDate: expired,
        locationId: 'fridge',
      );
      await inventory.consumeEntry(
        owner,
        entry.id,
        quantity: 1,
        operationId: const OperationId('consume-milk'),
      );

      final stock = OwnedStock(inventory);
      final listed = await stock.list(owner.value, forceRefresh: true);
      expect(listed, hasLength(1));
      expect(listed.single.id, 'milk');
      expect(listed.single.quantity, 0);
      expect(listed.single.expiries, isEmpty);
      expect(
        OwnedStock.expiredOf(listed, now: DateTime.utc(2026, 1, 1)),
        isEmpty,
      );
      expect(OwnedStock.soonOf(listed, now: DateTime.utc(2026, 1, 1)), isEmpty);

      final held = await stock.heldIn(
        const Collection(
          id: 'fridge',
          name: 'Fridge',
          productIds: [],
          userId: 'user',
        ),
      );
      expect(held, hasLength(1));
      expect(held.single.quantity, 0);
      expect(held.single.expiries, isEmpty);
    },
  );

  test(
    'a depleted batch is omitted from expiries while remaining batches stay (#336)',
    () async {
      final inventory = FakeInventoryApi();
      final soon = DateTime.utc(2027, 1, 1);
      final later = DateTime.utc(2027, 2, 1);
      final first = await inventory.addEntry(
        owner,
        product: milk,
        quantity: 1,
        operationId: const OperationId('soon'),
        expiryDate: soon,
      );
      await inventory.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('later'),
        expiryDate: later,
      );
      await inventory.consumeEntry(
        owner,
        first.id,
        quantity: 1,
        operationId: const OperationId('consume-soon'),
      );

      final listed = await OwnedStock(inventory).list(owner.value);
      expect(listed, hasLength(1));
      expect(listed.single.quantity, 2);
      expect(listed.single.expiries, hasLength(1));
      expect(listed.single.expiries.single.expirationDate, later);
    },
  );
}

/// Deletes nothing, so [listEntries] keeps returning the entry that was
/// removed. Models a cache that has not heard about the write yet.
class _StickyInventory implements InventoryEntryApi {
  final _entry = InventoryEntry(
    id: const InventoryEntryId('batch'),
    ownerId: const OwnerId('user'),
    product: const ProductSnapshot(productId: ProductId('milk'), name: 'Milk'),
    quantity: 1,
  );

  @override
  Future<List<InventoryEntry>> listEntries(OwnerId ownerId) async => [_entry];

  @override
  Future<void> deleteEntry(OwnerId ownerId, InventoryEntryId entryId) async {}

  @override
  Future<InventoryEntry> restoreEntry(InventoryEntry entry) =>
      throw UnimplementedError();

  @override
  Future<InventoryEntry> addEntry(
    OwnerId ownerId, {
    required ProductSnapshot product,
    required int quantity,
    required OperationId operationId,
    DateTime? expiryDate,
    bool estimated = false,
    bool? estimatedFromHistory,
    DateTime? registeredAt,
    String? locationId,
    String? notes,
    List<String> tags = const [],
  }) => throw UnimplementedError();

  @override
  Future<StockOutcome> consumeEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
  }) => throw UnimplementedError();

  @override
  Future<StockOutcome> discardEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
  }) => throw UnimplementedError();

  @override
  Future<InventoryEntry?> getEntry(OwnerId ownerId, InventoryEntryId entryId) =>
      throw UnimplementedError();

  @override
  Future<InventoryEntry> moveEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required String? locationId,
  }) => throw UnimplementedError();

  @override
  Future<InventoryEntry> setEntryExpiry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required DateTime? expiryDate,
    required bool estimated,
    bool? estimatedFromHistory,
    DateTime? registeredAt,
  }) => throw UnimplementedError();
}
