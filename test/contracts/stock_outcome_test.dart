import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

void main() {
  final owner = OwnerId('owner-1');
  final snapshot = ProductSnapshot(productId: ProductId('milk'), name: 'Milk');

  group('stock outcome', () {
    final outcome = StockOutcome(
      operationId: OperationId('op-1'),
      ownerId: owner,
      entries: [
        StockEntry(
          product: snapshot,
          quantity: 5,
          entryId: InventoryEntryId('entry-1'),
        ),
      ],
    );

    test('round-trips through JSON', () {
      final restored = StockOutcome.fromJson(outcome.toJson());

      expect(restored, outcome);
      expect(restored.entries.single.entryId, InventoryEntryId('entry-1'));
      expect(restored.entries.single.quantity, 5);
    });

    test('a duplicate application reports that nothing changed', () {
      final duplicate = StockOutcome(
        operationId: OperationId('op-1'),
        ownerId: owner,
        entries: outcome.entries,
        duplicate: true,
      );

      expect(duplicate.duplicate, isTrue);
      expect(outcome.duplicate, isFalse);
      expect(StockOutcome.fromJson(duplicate.toJson()).duplicate, isTrue);
      expect(duplicate, isNot(outcome));
    });
  });

  group('revert outcome', () {
    test('reports the shortfall of a partial revert', () {
      // 5 units were added and 2 consumed; reverting removes 3 and reports 2.
      const partial = RevertOutcome(
        operationId: OperationId('op-1'),
        ownerId: OwnerId('owner-1'),
        reverted: true,
        shortfall: 2,
      );
      final restored = RevertOutcome.fromJson(partial.toJson());

      expect(restored, partial);
      expect(restored.shortfall, 2);
      expect(restored.reverted, isTrue);
      expect(partial.toJson()['shortfall'], 2);
    });

    test('a full revert has no shortfall', () {
      const full = RevertOutcome(
        operationId: OperationId('op-1'),
        ownerId: OwnerId('owner-1'),
        reverted: true,
      );

      expect(full.shortfall, 0);
      expect(RevertOutcome.fromJson(full.toJson()), full);
    });

    test('an unknown operation reports that nothing was reverted', () {
      const missing = RevertOutcome(
        operationId: OperationId('op-404'),
        ownerId: OwnerId('owner-1'),
        reverted: false,
      );

      expect(missing.reverted, isFalse);
      expect(RevertOutcome.fromJson(missing.toJson()), missing);
    });
  });
}
