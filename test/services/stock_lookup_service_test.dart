import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_command.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/services/stock_lookup_service.dart';

void main() {
  const owner = OwnerId('user');
  const milk = ProductSnapshot(
    productId: ProductId('milk'),
    name: 'Milk',
    barcode: '1234567',
  );
  const milkChocolate = ProductSnapshot(
    productId: ProductId('milk-chocolate'),
    name: 'Milk chocolate',
    barcode: '7654321',
  );

  group('StockLookupService', () {
    test(
      'a barcode match reports total quantity and soonest expiry without add-stock',
      () async {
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
          operationId: const OperationId('later'),
          expiryDate: DateTime.utc(2027, 5, 1),
        );
        await inventory.addEntry(
          owner,
          product: milk,
          quantity: 1,
          operationId: const OperationId('soonest'),
          expiryDate: DateTime.utc(2027, 3, 1),
        );
        inventory.appliedCommands.clear();

        final result = await StockLookupService(
          inventory,
        ).lookup(owner, '1234567');

        expect(result, isA<StockLookupMatch>());
        final match = result as StockLookupMatch;
        expect(match.productId, milk.productId);
        expect(match.name, 'Milk');
        expect(match.quantity, 4);
        expect(match.soonestExpiry, DateTime.utc(2027, 3, 1));
        expect(match.batches.map((b) => b.expiryDate), [
          DateTime.utc(2027, 3, 1),
          DateTime.utc(2027, 5, 1),
          null,
        ]);
        // Read-only: the lookup applied no stock command.
        expect(inventory.appliedCommands, isEmpty);
      },
    );

    test(
      'a name match is case-insensitive and prefers the exact name',
      () async {
        final inventory = FakeInventoryApi();
        await inventory.addEntry(
          owner,
          product: milkChocolate,
          quantity: 5,
          operationId: const OperationId('chocolate'),
        );
        await inventory.addEntry(
          owner,
          product: milk,
          quantity: 2,
          operationId: const OperationId('plain'),
          expiryDate: DateTime.utc(2027, 1, 15),
        );

        final result = await StockLookupService(
          inventory,
        ).lookup(owner, 'MILK');

        expect(result, isA<StockLookupMatch>());
        final match = result as StockLookupMatch;
        expect(match.productId, milk.productId);
        expect(match.quantity, 2);
        expect(match.soonestExpiry, DateTime.utc(2027, 1, 15));
        expect(inventory.appliedCommands, isEmpty);
      },
    );

    test('an unknown barcode is not registered', () async {
      final inventory = FakeInventoryApi();
      await inventory.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('plain'),
      );
      inventory.appliedCommands.clear();

      final result = await StockLookupService(
        inventory,
      ).lookup(owner, '9999999');

      expect(result, isA<StockLookupNotRegistered>());
      expect(inventory.appliedCommands, isEmpty);
    });

    test('an unknown name is not registered', () async {
      final inventory = FakeInventoryApi();
      await inventory.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('plain'),
      );
      inventory.appliedCommands.clear();

      final result = await StockLookupService(
        inventory,
      ).lookup(owner, 'yogurt');

      expect(result, isA<StockLookupNotRegistered>());
      expect(inventory.appliedCommands, isEmpty);
    });

    test('a fully consumed product is not in stock', () async {
      final inventory = FakeInventoryApi();
      await inventory.addEntry(
        owner,
        product: milk,
        quantity: 1,
        operationId: const OperationId('plain'),
      );
      await inventory.applyStock(
        ConsumeStockCommand(
          operationId: const OperationId('consumed'),
          ownerId: owner,
          lines: const [StockLine(product: milk, quantity: 1)],
          occurredAt: DateTime.utc(2027, 1, 1),
        ),
      );
      inventory.appliedCommands.clear();

      final result = await StockLookupService(
        inventory,
      ).lookup(owner, '1234567');

      expect(result, isA<StockLookupNotRegistered>());
      expect(inventory.appliedCommands, isEmpty);
    });

    test('a query too short to search is not registered', () async {
      final inventory = FakeInventoryApi();
      final result = await StockLookupService(inventory).lookup(owner, 'x');
      expect(result, isA<StockLookupNotRegistered>());
      expect(inventory.appliedCommands, isEmpty);
    });
  });
}
