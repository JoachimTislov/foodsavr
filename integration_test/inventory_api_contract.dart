// The shared InventoryApi contract suite (#771).
//
// Every adapter of the inventory domain must pass it: the in-memory fake of
// lib/domains/inventory/testing.dart, the Firestore adapter over
// fake_cloud_firestore in the unit test, and the same adapter against the
// Firestore emulator in integration_test/inventory_api_test.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_command.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/inventory/api.dart';

/// The contract suite's product, shared by every adapter run.
const milk = ProductSnapshot(productId: ProductId('milk'), name: 'Milk');

final occurredAt = DateTime.utc(2026, 12, 9);

/// Runs the contract suite of #771 against the [InventoryApi] that
/// [factory] builds, one fresh instance per test. The emulator run signs
/// its own owner in and passes it along.
void runInventoryApiContractTests(
  String name,
  Future<InventoryApi> Function() factory, {
  OwnerId owner = const OwnerId('owner'),
}) {
  AddStockCommand addStock(String operation, double quantity) =>
      AddStockCommand(
        operationId: OperationId(operation),
        ownerId: owner,
        lines: [StockLine(product: milk, quantity: quantity)],
        occurredAt: occurredAt,
      );

  ConsumeStockCommand consumeStock(String operation, double quantity) =>
      ConsumeStockCommand(
        operationId: OperationId(operation),
        ownerId: owner,
        lines: [StockLine(product: milk, quantity: quantity)],
        occurredAt: occurredAt,
      );

  DiscardStockCommand discardStock(String operation, double quantity) =>
      DiscardStockCommand(
        operationId: OperationId(operation),
        ownerId: owner,
        lines: [StockLine(product: milk, quantity: quantity)],
        occurredAt: occurredAt,
      );

  group('InventoryApi contract ($name)', () {
    late InventoryApi api;

    setUp(() async {
      api = await factory();
    });

    test('add creates stock and a later add increments it', () async {
      final created = await api.applyStock(addStock('add-create', 4));
      expect(created.duplicate, false);
      expect(created.entries.single.product, milk);
      expect(created.entries.single.quantity, 4);

      final incremented = await api.applyStock(addStock('add-more', 3));
      expect(incremented.duplicate, false);
      expect(incremented.entries.single.quantity, 7);
    });

    test('re-applying the same operationId is a no-op duplicate', () async {
      await api.applyStock(addStock('add-once', 5));

      final again = await api.applyStock(addStock('add-once', 5));
      expect(again.duplicate, true);
      expect(again.entries.single.quantity, 5);

      // Nothing was added twice: consuming the five that are there leaves
      // nothing, and the stock never went above them.
      final consumed = await api.applyStock(consumeStock('check', 10));
      expect(consumed.entries.single.quantity, 0);
    });

    test('consume and discard reduce stock without going negative', () async {
      await api.applyStock(addStock('fill', 6));

      final consumed = await api.applyStock(consumeStock('take-2', 2));
      expect(consumed.entries.single.quantity, 4);

      final discarded = await api.applyStock(discardStock('toss-5', 5));
      expect(discarded.entries.single.quantity, 0);

      final beyond = await api.applyStock(consumeStock('take-more', 1));
      expect(beyond.entries.single.quantity, 0);
    });

    test('revertEffect removes added stock and reverts only once', () async {
      await api.applyStock(addStock('revertible', 5));

      final reverted = await api.revertEffect(owner, OperationId('revertible'));
      expect(reverted.reverted, true);
      expect(reverted.shortfall, 0);

      // The added stock is gone.
      final consumed = await api.applyStock(consumeStock('gone', 1));
      expect(consumed.entries.single.quantity, 0);

      final again = await api.revertEffect(owner, OperationId('revertible'));
      expect(again.reverted, false);
      expect(again.shortfall, 0);

      final missing = await api.revertEffect(owner, OperationId('nope'));
      expect(missing.reverted, false);
      expect(missing.shortfall, 0);
    });

    test(
      'reverting a partially consumed add reports the shortfall (D6)',
      () async {
        await api.applyStock(addStock('partial', 5));
        await api.applyStock(consumeStock('eat-2', 2));

        final reverted = await api.revertEffect(owner, OperationId('partial'));
        expect(reverted.reverted, true);
        // 2 units were already eaten, so only the remaining 3 could be
        // removed, and the shortfall reports the unrestorable 2.
        expect(reverted.shortfall, 2);

        final consumed = await api.applyStock(consumeStock('empty', 1));
        expect(consumed.entries.single.quantity, 0);
      },
    );

    test('reverting a consume puts the taken units back', () async {
      await api.applyStock(addStock('stock-3', 3));
      await api.applyStock(consumeStock('revert-take-2', 2));

      final reverted = await api.revertEffect(
        owner,
        OperationId('revert-take-2'),
      );
      expect(reverted.reverted, true);
      expect(reverted.shortfall, 0);

      final consumed = await api.applyStock(consumeStock('all-three', 3));
      expect(consumed.entries.single.quantity, 0);
    });
  });
}
