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

/// A fresh product per test, so no two tests share a document and stock can
/// never leak from one test into the next — the emulator's admin-endpoint
/// cleanup is not relied on.
var _productCounter = 0;
ProductSnapshot freshProduct() => ProductSnapshot(
  productId: ProductId('milk-${_productCounter++}'),
  name: 'Milk',
);

final occurredAt = DateTime.utc(2026, 12, 9);

/// Runs the contract suite of #771 against the [InventoryApi] that
/// [factory] builds, one fresh instance per test. The emulator run signs
/// its own owner in and passes it along.
void runInventoryApiContractTests(
  String name,
  Future<InventoryApi> Function() factory, {
  OwnerId owner = const OwnerId('owner'),
}) {
  AddStockCommand addStock(
    String operation,
    double quantity,
    ProductSnapshot product,
  ) => AddStockCommand(
    operationId: OperationId(operation),
    ownerId: owner,
    lines: [StockLine(product: product, quantity: quantity)],
    occurredAt: occurredAt,
  );

  ConsumeStockCommand consumeStock(
    String operation,
    double quantity,
    ProductSnapshot product,
  ) => ConsumeStockCommand(
    operationId: OperationId(operation),
    ownerId: owner,
    lines: [StockLine(product: product, quantity: quantity)],
    occurredAt: occurredAt,
  );

  DiscardStockCommand discardStock(
    String operation,
    double quantity,
    ProductSnapshot product,
  ) => DiscardStockCommand(
    operationId: OperationId(operation),
    ownerId: owner,
    lines: [StockLine(product: product, quantity: quantity)],
    occurredAt: occurredAt,
  );

  group('InventoryApi contract ($name)', () {
    late InventoryApi api;
    late ProductSnapshot product;

    setUp(() async {
      api = await factory();
      product = freshProduct();
    });

    test('add creates stock and a later add increments it', () async {
      final created = await api.applyStock(addStock('add-create', 4, product));
      expect(created.duplicate, false);
      expect(created.entries.single.product, product);
      expect(created.entries.single.quantity, 4);

      final incremented = await api.applyStock(
        addStock('add-more', 3, product),
      );
      expect(incremented.duplicate, false);
      expect(incremented.entries.single.quantity, 7);
    });

    test('re-applying the same operationId is a no-op duplicate', () async {
      await api.applyStock(addStock('add-once', 5, product));

      final again = await api.applyStock(addStock('add-once', 5, product));
      expect(again.duplicate, true);
      expect(again.entries.single.quantity, 5);

      // Nothing was added twice: consuming the five that are there leaves
      // nothing, and the stock never went above them.
      final consumed = await api.applyStock(consumeStock('check', 10, product));
      expect(consumed.entries.single.quantity, 0);
    });

    test('consume and discard reduce stock without going negative', () async {
      await api.applyStock(addStock('fill', 6, product));

      final consumed = await api.applyStock(consumeStock('take-2', 2, product));
      expect(consumed.entries.single.quantity, 4);

      final discarded = await api.applyStock(
        discardStock('toss-5', 5, product),
      );
      expect(discarded.entries.single.quantity, 0);

      final beyond = await api.applyStock(
        consumeStock('take-more', 1, product),
      );
      expect(beyond.entries.single.quantity, 0);
    });

    test('revertEffect removes added stock and reverts only once', () async {
      await api.applyStock(addStock('revertible', 5, product));

      final reverted = await api.revertEffect(owner, OperationId('revertible'));
      expect(reverted.reverted, true);
      expect(reverted.shortfall, 0);

      // The added stock is gone.
      final consumed = await api.applyStock(consumeStock('gone', 1, product));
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
        await api.applyStock(addStock('partial', 5, product));
        await api.applyStock(consumeStock('eat-2', 2, product));

        final reverted = await api.revertEffect(owner, OperationId('partial'));
        expect(reverted.reverted, true);
        // 2 units were already eaten, so only the remaining 3 could be
        // removed, and the shortfall reports the unrestorable 2.
        expect(reverted.shortfall, 2);

        final consumed = await api.applyStock(
          consumeStock('empty', 1, product),
        );
        expect(consumed.entries.single.quantity, 0);
      },
    );

    test('reverting a consume puts the taken units back', () async {
      await api.applyStock(addStock('stock-3', 3, product));
      await api.applyStock(consumeStock('revert-take-2', 2, product));

      final reverted = await api.revertEffect(
        owner,
        OperationId('revert-take-2'),
      );
      expect(reverted.reverted, true);
      expect(reverted.shortfall, 0);

      final consumed = await api.applyStock(
        consumeStock('all-three', 3, product),
      );
      expect(consumed.entries.single.quantity, 0);
    });
  });

  group('InventoryEntryApi contract ($name)', () {
    // Every adapter this suite runs against owns its stock, so it also
    // implements the entry-scoped surface on the same object.
    late InventoryEntryApi api;
    late ProductSnapshot product;

    setUp(() async {
      api = (await factory()) as InventoryEntryApi;
      product = freshProduct();
    });

    test('setEntryExpiry confirms an estimate on its own entry only', () async {
      final registeredAt = DateTime.utc(2026, 12, 9, 8);
      final entry = await api.addEntry(
        owner,
        product: product,
        quantity: 2,
        operationId: const OperationId('add-est'),
        expiryDate: DateTime.utc(2026, 12, 15),
        estimated: true,
        registeredAt: registeredAt,
      );
      final other = await api.addEntry(
        owner,
        product: product,
        quantity: 1,
        operationId: const OperationId('add-other'),
        expiryDate: DateTime.utc(2026, 12, 15),
        estimated: true,
        registeredAt: registeredAt,
      );

      final confirmed = await api.setEntryExpiry(
        owner,
        entry.id,
        expiryDate: DateTime.utc(2026, 12, 20),
        estimated: false,
      );

      expect(confirmed.expiryDate, DateTime.utc(2026, 12, 20));
      expect(confirmed.estimated, false);
      expect(confirmed.estimatedFromHistory, isNull);
      expect(confirmed.registeredAt, registeredAt);

      final untouched = await api.getEntry(owner, other.id);
      expect(untouched!.estimated, true);
      expect(untouched.expiryDate, DateTime.utc(2026, 12, 15));
    });

    test('moveEntry relocates only its own entry', () async {
      final entry = await api.addEntry(
        owner,
        product: product,
        quantity: 2,
        operationId: const OperationId('add-1'),
        locationId: 'fridge',
      );
      await api.addEntry(
        owner,
        product: product,
        quantity: 1,
        operationId: const OperationId('add-2'),
        locationId: 'fridge',
      );

      final moved = await api.moveEntry(owner, entry.id, locationId: 'freezer');

      expect(moved.locationId, 'freezer');
      final listed = await api.listEntries(owner);
      expect(listed.where((e) => e.locationId == 'fridge'), hasLength(1));

      final unassigned = await api.moveEntry(owner, entry.id, locationId: null);
      expect(unassigned.locationId, isNull);
    });

    test(
      'consume and discard take soonest-expiring batches before undated (#336)',
      () async {
        final stockApi = api as InventoryApi;
        final soon = DateTime.utc(2026, 12, 12);
        final late = DateTime.utc(2026, 12, 24);
        final undated = await api.addEntry(
          owner,
          product: product,
          quantity: 1,
          operationId: const OperationId('order-undated'),
        );
        final lateEntry = await api.addEntry(
          owner,
          product: product,
          quantity: 2,
          operationId: const OperationId('order-late'),
          expiryDate: late,
        );
        final soonEntry = await api.addEntry(
          owner,
          product: product,
          quantity: 2,
          operationId: const OperationId('order-soon'),
          expiryDate: soon,
        );

        await stockApi.applyStock(consumeStock('order-consume-1', 1, product));
        expect((await api.getEntry(owner, soonEntry.id))!.quantity, 1);
        expect((await api.getEntry(owner, lateEntry.id))!.quantity, 2);
        expect((await api.getEntry(owner, undated.id))!.quantity, 1);

        await stockApi.applyStock(discardStock('order-discard-2', 2, product));
        expect((await api.getEntry(owner, soonEntry.id))!.quantity, 0);
        expect((await api.getEntry(owner, lateEntry.id))!.quantity, 1);
        expect((await api.getEntry(owner, undated.id))!.quantity, 1);

        await stockApi.applyStock(
          consumeStock('order-consume-rest', 2, product),
        );
        expect((await api.getEntry(owner, lateEntry.id))!.quantity, 0);
        expect((await api.getEntry(owner, undated.id))!.quantity, 0);
      },
    );

    test(
      'restoreEntry recreates a deleted entry with its exact fields including 0 quantity (#350)',
      () async {
        final registeredAt = DateTime.utc(2026, 12, 9, 8);
        final entry = await api.addEntry(
          owner,
          product: product,
          quantity: 1,
          operationId: const OperationId('restore-seed'),
          expiryDate: DateTime.utc(2026, 12, 18),
          estimated: true,
          estimatedFromHistory: true,
          registeredAt: registeredAt,
          locationId: 'fridge',
          notes: 'opened',
          tags: const ['dairy'],
        );
        await api.consumeEntry(
          owner,
          entry.id,
          quantity: 1,
          operationId: const OperationId('restore-deplete'),
        );
        final depleted = (await api.getEntry(owner, entry.id))!;
        expect(depleted.quantity, 0);

        await api.deleteEntry(owner, entry.id);
        expect(await api.getEntry(owner, entry.id), isNull);

        final restored = await api.restoreEntry(depleted);
        expect(restored.id, depleted.id);
        expect(restored.quantity, 0);
        expect(restored.expiryDate, depleted.expiryDate);
        expect(restored.estimated, isTrue);
        expect(restored.estimatedFromHistory, isTrue);
        expect(restored.registeredAt, registeredAt);
        expect(restored.locationId, 'fridge');
        expect(restored.notes, 'opened');
        expect(restored.tags, ['dairy']);
      },
    );
  });
}
