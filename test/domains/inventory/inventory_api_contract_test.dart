import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_command.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/inventory/src/firestore_inventory_api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';

import '../../../integration_test/inventory_api_contract.dart';

/// This file's own product for the FakeInventoryApi group below.
const milk = ProductSnapshot(productId: ProductId('milk'), name: 'Milk');

void main() {
  runInventoryApiContractTests(
    'FakeInventoryApi',
    () async => FakeInventoryApi(),
  );

  runInventoryApiContractTests('FirestoreInventoryApi', () async {
    final firestore = FakeFirebaseFirestore();
    return FirestoreInventoryApi(firestore);
  });

  group('FakeInventoryApi', () {
    test('scopes effect keys by both ownerId and operationId', () async {
      final api = FakeInventoryApi();
      const ownerA = OwnerId('owner-a');
      const ownerB = OwnerId('owner-b');
      const op = OperationId('shared-op');
      const bread = ProductSnapshot(
        productId: ProductId('bread'),
        name: 'Bread',
      );

      final firstA = await api.applyStock(
        AddStockCommand(
          operationId: op,
          ownerId: ownerA,
          lines: const [StockLine(product: milk, quantity: 2)],
          occurredAt: occurredAt,
        ),
      );
      expect(firstA.duplicate, false);
      expect(api.hasEffect(ownerA, op), true);
      expect(api.hasEffect(ownerB, op), false);

      // Owner B reusing the same operationId is independent of owner A.
      final firstB = await api.applyStock(
        AddStockCommand(
          operationId: op,
          ownerId: ownerB,
          lines: const [StockLine(product: bread, quantity: 3)],
          occurredAt: occurredAt,
        ),
      );
      expect(firstB.duplicate, false);
      expect(api.hasEffect(ownerB, op), true);
      expect(api.stockOf(const ProductId('milk')), 2);
      expect(api.stockOf(const ProductId('bread')), 3);

      // Repeating owner A's own operation remains a duplicate.
      final repeatA = await api.applyStock(
        AddStockCommand(
          operationId: op,
          ownerId: ownerA,
          lines: const [StockLine(product: milk, quantity: 2)],
          occurredAt: occurredAt,
        ),
      );
      expect(repeatA.duplicate, true);
      expect(api.stockOf(const ProductId('milk')), 2);

      // Reverting owner B's effect leaves owner A's effect intact.
      final revertedB = await api.revertEffect(ownerB, op);
      expect(revertedB.reverted, true);
      expect(api.hasEffect(ownerB, op), false);
      expect(api.hasEffect(ownerA, op), true);
      expect(api.stockOf(const ProductId('bread')), 0);
      expect(api.stockOf(const ProductId('milk')), 2);
    });

    test(
      'rejects fractional quantities consistently with Firestore adapter',
      () async {
        final api = FakeInventoryApi();
        await expectLater(
          api.applyStock(
            AddStockCommand(
              operationId: const OperationId('frac'),
              ownerId: const OwnerId('owner-a'),
              lines: const [StockLine(product: milk, quantity: 0.4)],
              occurredAt: occurredAt,
            ),
          ),
          throwsArgumentError,
        );
        expect(api.appliedCommands, isEmpty);
        expect(api.stockOf(const ProductId('milk')), 0);
      },
    );
  });
}
