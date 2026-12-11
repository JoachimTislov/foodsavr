import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/expiry_review_queue.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/stocked_product.dart';

void main() {
  test('reviews shortest estimates first, prioritizing defaults on ties', () {
    StockedProduct item(
      String id,
      int day, {
      bool history = false,
      String? category,
    }) => StockedProduct(
      product: Product(
        id: id,
        name: id,
        description: '',
        userId: 'u',
        category: category,
      ),
      expiries: [
        ExpiryEntry(
          quantity: 1,
          estimated: true,
          estimatedFromHistory: history,
          expirationDate: DateTime(2027, 1, day),
        ),
      ],
    );
    final products = [
      item('history', 4, history: true),
      item('default', 4),
      item('first', 2),
      item('cans', 1, category: 'pantry'),
    ];
    expect(expiryReviewQueue(products).map((b) => b.product.id), [
      'first',
      'default',
      'history',
    ]);
    expect(
      expiryReviewQueue(products, includeLongLife: true).first.product.id,
      'cans',
    );
  });
}
