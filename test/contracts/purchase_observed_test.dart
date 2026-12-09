import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

void main() {
  final observed = PurchaseObserved(
    observationId: 'obs-1',
    ownerId: OwnerId('owner-1'),
    occurredAt: DateTime.utc(2026, 12, 9, 10, 15),
    store: 'store-1',
    items: [
      PurchasedItem(
        product: ProductSnapshot(
          productId: ProductId('milk'),
          name: 'Milk',
          unit: 'pcs',
        ),
        quantity: 2,
        unitPrice: 24.9,
        currency: 'NOK',
      ),
      PurchasedItem(
        product: ProductSnapshot(productId: ProductId('flour'), name: 'Flour'),
        quantity: 1,
      ),
    ],
  );

  test('round-trips through JSON', () {
    final restored = PurchaseObserved.fromJson(observed.toJson());

    expect(restored, observed);
    expect(restored.items, hasLength(2));
    expect(restored.items.first.unitPrice, 24.9);
    expect(restored.items.first.currency, 'NOK');
    expect(restored.items.last.unitPrice, isNull);
    expect(restored.toJson(), observed.toJson());
  });

  test('serializes the time in UTC', () {
    expect(observed.toJson()['occurredAt'], '2026-12-09T10:15:00.000Z');
  });

  test('an observation without a store leaves it null', () {
    final bare = PurchaseObserved(
      observationId: 'obs-2',
      ownerId: OwnerId('owner-1'),
      occurredAt: DateTime.utc(2026, 12, 9),
      items: const [],
    );

    expect(bare.store, isNull);
    expect(PurchaseObserved.fromJson(bare.toJson()), bare);
  });

  test('observations with different items are not equal', () {
    final other = PurchaseObserved(
      observationId: 'obs-1',
      ownerId: OwnerId('owner-1'),
      occurredAt: DateTime.utc(2026, 12, 9, 10, 15),
      store: 'store-1',
      items: const [],
    );

    expect(other, isNot(observed));
  });
}
