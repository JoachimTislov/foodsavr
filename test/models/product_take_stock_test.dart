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
      (expirationDate: soon, quantity: 2),
      (expirationDate: later, quantity: 1),
      (expirationDate: null, quantity: 1),
    ]);
    expect(left.expiries, isEmpty);
    expect(left.nonExpiringQuantity, 1);
    expect(takes.fold(left, (p, take) => p.returnStock(take)).quantity, 5);
  });

  test('never takes more than the stock', () {
    final (product: left, :takes) = product.takeStock(9);

    expect(left.quantity, 0);
    expect(takes.fold(0, (sum, take) => sum + take.quantity), 5);
  });
}
