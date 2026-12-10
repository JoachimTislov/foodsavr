import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';

void main() {
  final soon = DateTime(2030, 1, 1);
  final later = DateTime(2030, 2, 1);
  final product = Product(
    id: 'p',
    name: 'Milk',
    description: '',
    userId: 'user',
    nonExpiringQuantity: 2,
    expiries: [
      ExpiryEntry(quantity: 1, expirationDate: later),
      ExpiryEntry(quantity: 2, expirationDate: soon),
    ],
  );

  test('takes soonest expiries first, then non-expiring stock', () {
    final (product: left, :takes) = product.takeStock(4);

    expect(takes, [
      (
        expirationDate: soon,
        quantity: 2,
        estimated: false,
        registeredAt: null,
        unmatched: false,
      ),
      (
        expirationDate: later,
        quantity: 1,
        estimated: false,
        registeredAt: null,
        unmatched: false,
      ),
      (
        expirationDate: null,
        quantity: 1,
        estimated: false,
        registeredAt: null,
        unmatched: false,
      ),
    ]);
    expect(left.expiries, isEmpty);
    expect(left.nonExpiringQuantity, 1);
    expect(takes.fold(left, (p, take) => p.returnStock(take)).quantity, 5);
  });

  test('depleted confirmed batches still inform shelf life', () {
    final registered = DateTime(2029, 12, 25);
    final confirmed = product.copyWith(
      expiries: [
        ExpiryEntry(
          quantity: 1,
          expirationDate: soon,
          registeredAt: registered,
        ),
      ],
      nonExpiringQuantity: 0,
    );
    final (product: emptied, :takes) = confirmed.takeStock(1);
    final reloaded = Product.fromJson(emptied.toJson());
    expect(reloaded.expiries, isEmpty);
    expect(reloaded.observedShelfLifeDays, 7);
    expect(confirmed.adjustQuantity(-1).observedShelfLifeDays, 7);
    expect(reloaded.returnStock(takes.single).observedShelfLifeDays, 7);
  });

  test('restores a taken estimate with its registration time', () {
    final registered = DateTime(2029, 12, 25);
    final estimated = ExpiryEntry(
      quantity: 1,
      expirationDate: soon,
      registeredAt: registered,
      estimated: true,
    );
    final (product: emptied, :takes) = product
        .copyWith(expiries: [estimated])
        .takeStock(1);
    final restored = emptied.returnStock(takes.single);
    expect(restored.expiries.single, estimated);
    expect(restored.observedShelfLifeDays, isNull);
  });

  test('same-day undo counts the archived observation once', () {
    final confirmed = product.copyWith(
      expiries: [
        ExpiryEntry(
          quantity: 1,
          expirationDate: DateTime(2030, 1, 1, 18, 30),
          registeredAt: DateTime(2029, 12, 25, 12),
        ),
        ExpiryEntry(
          quantity: 1,
          expirationDate: later,
          registeredAt: DateTime(2030, 1, 31),
        ),
      ],
    );
    final (product: depleted, :takes) = confirmed.takeStock(1);
    final estimated = depleted.withExpiry(soon, estimated: true);
    final restored = estimated.returnStock(takes.single);
    expect(restored.observedShelfLifeDays, 4);
    expect(restored.expiries.last.expirationDate, takes.single.expirationDate);
  });

  test('deduplicates an archived observation restored with UTC timestamps', () {
    final confirmed = product.copyWith(
      expiries: [
        ExpiryEntry(
          quantity: 1,
          expirationDate: DateTime(2030, 1, 1, 18, 30),
          registeredAt: DateTime(2029, 12, 25, 12),
        ),
        ExpiryEntry(
          quantity: 1,
          expirationDate: later,
          registeredAt: DateTime(2030, 1, 31),
        ),
      ],
    );
    final (product: depleted, :takes) = confirmed.takeStock(1);
    final restored = depleted.withExpiry(
      takes.single.expirationDate!.toUtc(),
      registeredAt: takes.single.registeredAt!.toUtc(),
    );
    expect(restored.observedShelfLifeDays, 4);
  });

  test('uses the ten newest distinct active and archived observations', () {
    final confirmed = product.copyWith(
      expiries: [
        for (var day = 1; day <= 6; day++)
          ExpiryEntry(
            quantity: 1,
            registeredAt: DateTime(2030, 1, day),
            expirationDate: DateTime(2030, 1, day + 30),
          ),
        for (var day = 1; day <= 6; day++)
          ExpiryEntry(
            quantity: 1,
            registeredAt: DateTime(2030, 3, day),
            expirationDate: DateTime(2030, 3, day + 2),
          ),
      ],
    );
    expect(confirmed.observedShelfLifeDays, 2);
    final (product: partlyUsed, :takes) = confirmed.takeStock(3);
    expect(partlyUsed.shelfLifeHistory, hasLength(3));
    expect(partlyUsed.observedShelfLifeDays, 2);
    final restored = partlyUsed.returnStock(takes.first);
    expect(restored.observedShelfLifeDays, 2);
  });

  test('never takes more than the stock', () {
    final (product: left, :takes) = product.takeStock(9);

    expect(left.quantity, 0);
    expect(takes.fold(0, (sum, take) => sum + take.quantity), 5);
  });
}
