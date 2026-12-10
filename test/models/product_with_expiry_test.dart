import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';

void main() {
  final product = Product(
    id: 'p',
    name: 'Milk',
    description: '',
    userId: 'u',
    expiries: [ExpiryEntry(quantity: 2, expirationDate: DateTime(2027, 1, 1))],
  );

  test('a new day is appended', () {
    final changed = product.withExpiry(DateTime(2027, 2, 1), quantity: 3);

    expect(changed.expiries, hasLength(2));
    expect(changed.expiries.last.quantity, 3);
    expect(changed.quantity, 5);
  });

  test('the same calendar day is merged', () {
    final changed = product.withExpiry(DateTime(2027, 1, 1, 15));

    expect(changed.expiries.single.quantity, 3);
  });

  test('same-day estimated and confirmed batches stay separate', () {
    final date = DateTime(2027, 1, 1);
    final estimatedAt = DateTime(2026, 12, 20);
    final confirmedAt = DateTime(2026, 12, 28);
    final split = product
        .copyWith(expiries: [])
        .withExpiry(
          date,
          estimated: true,
          unmatched: true,
          registeredAt: estimatedAt,
        )
        .withExpiry(date, registeredAt: confirmedAt);

    expect(split.expiries, hasLength(2));
    expect(split.expiries.first.estimated, isTrue);
    expect(split.expiries.first.unmatched, isTrue);
    expect(split.expiries.last.estimated, isFalse);
    expect(split.expiries.last.registeredAt, confirmedAt);
  });

  test('confirming onto an occupied date keeps both registration times', () {
    final date = DateTime(2027, 1, 1);
    final first = DateTime(2026, 12, 1);
    final second = DateTime(2026, 12, 8);
    final split = product
        .copyWith(expiries: [])
        .withExpiry(date, registeredAt: first)
        .withExpiry(date, unmatched: true, registeredAt: second);

    expect(split.expiries.map((e) => e.registeredAt), [first, second]);
  });
}
