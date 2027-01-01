import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/services/owned_stock.dart';

StockedProduct _expiringIn(String id, int days) {
  final now = DateTime.now();
  return StockedProduct(
    product: Product(
      id: id,
      name: 'Product $id',
      description: '',
      userId: 'user-1',
    ),
    expiries: [
      ExpiryEntry(
        quantity: 1,
        expirationDate: DateTime(now.year, now.month, now.day + days),
      ),
    ],
  );
}

void main() {
  test('sorts each expiry list by the entries that qualify for it', () {
    final expired = _expiringIn('expired', -2);
    final soon = _expiringIn('soon', 0);
    final mixed = _expiringIn('mixed', -3).copyWith(
      expiries: [
        ..._expiringIn('later', 7).expiries,
        ..._expiringIn('past', -3).expiries,
        ..._expiringIn('tomorrow', 1).expiries,
      ],
    );
    final products = [mixed, expired, soon, _expiringIn('later', 7)];

    expect(OwnedStock.expiredOf(products).map((p) => p.id), [
      'mixed',
      'expired',
    ]);
    expect(OwnedStock.soonOf(products).map((p) => p.id), ['soon', 'mixed']);
  });

  group('expired stock', () {
    test('returns expired products oldest first', () {
      final products = [
        _expiringIn('minus1', -1),
        _expiringIn('in3', 3),
        _expiringIn('minus10', -10),
        _expiringIn('today', 0),
      ];

      expect(OwnedStock.expiredOf(products).map((p) => p.id), [
        'minus10',
        'minus1',
      ]);
    });

    test('excludes products without an expiry', () {
      final products = [
        const StockedProduct(
          product: Product(
            id: 'plain',
            name: 'Plain',
            description: '',
            userId: 'user-1',
          ),
        ),
      ];

      expect(OwnedStock.expiredOf(products), isEmpty);
    });
  });
}
