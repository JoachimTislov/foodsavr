import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/constants/stock_status.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/stocked_product.dart';

const _catalog = Product(
  id: '1',
  name: 'Milk',
  description: '',
  userId: 'user-1',
);

StockedProduct _expiringIn(int days) {
  final now = DateTime.now();
  return StockedProduct(
    product: _catalog,
    expiries: [
      ExpiryEntry(
        quantity: 1,
        expirationDate: DateTime(now.year, now.month, now.day + days),
      ),
    ],
  );
}

StockedProduct _expiringOn(DateTime date) => StockedProduct(
  product: _catalog,
  expiries: [ExpiryEntry(quantity: 1, expirationDate: date)],
);

void main() {
  group('StockedProduct expiring-soon window', () {
    test('defaults to 6 days', () {
      expect(_expiringIn(6).isExpiringSoon, isTrue);
      expect(_expiringIn(7).isExpiringSoon, isFalse);
      expect(_expiringIn(6).status, ProductStatus.expiringSoon);
      expect(_expiringIn(7).status, ProductStatus.fresh);
    });

    test('isExpiringSoonWithin honors a custom window', () {
      expect(_expiringIn(10).isExpiringSoonWithin(10), isTrue);
      expect(_expiringIn(11).isExpiringSoonWithin(10), isFalse);
      expect(_expiringIn(4).isExpiringSoonWithin(3), isFalse);
    });

    test('today is never inside the window; it is its own state', () {
      expect(_expiringIn(0).isExpiringSoonWithin(3), isFalse);
      expect(_expiringIn(0).statusWithin(3), ProductStatus.expiringSoon);
    });

    test('statusWithin follows the window; expired stays expired', () {
      expect(_expiringIn(5).statusWithin(3), ProductStatus.fresh);
      expect(_expiringIn(5).statusWithin(5), ProductStatus.expiringSoon);
      expect(_expiringIn(-1).statusWithin(30), ProductStatus.expired);
    });
  });

  group('StockedProduct expiry at a fixed date', () {
    final now = DateTime(2026, 3, 10, 12);

    test('a date before today is expired', () {
      final product = _expiringOn(DateTime(2026, 3, 9));
      expect(product.isExpiredAt(now), isTrue);
      expect(product.daysUntilExpirationAt(now), -1);
      expect(product.statusWithin(6, now: now), ProductStatus.expired);
    });

    test('today is expiring today, not expired', () {
      final product = _expiringOn(DateTime(2026, 3, 10));
      expect(product.isExpiredAt(now), isFalse);
      expect(product.isExpiringTodayAt(now), isTrue);
      expect(product.daysUntilExpirationAt(now), 0);
      expect(product.statusWithin(6, now: now), ProductStatus.expiringSoon);
    });

    test('inside the window is expiring soon', () {
      final product = _expiringOn(DateTime(2026, 3, 16));
      expect(product.isExpiringSoonWithin(6, now: now), isTrue);
      expect(product.statusWithin(6, now: now), ProductStatus.expiringSoon);
    });

    test('beyond the window is fresh', () {
      final product = _expiringOn(DateTime(2026, 3, 17));
      expect(product.isExpiringSoonWithin(6, now: now), isFalse);
      expect(product.statusWithin(6, now: now), ProductStatus.fresh);
    });

    test('the calendar day changes at midnight', () {
      final product = _expiringOn(DateTime(2026, 3, 11));
      final beforeMidnight = DateTime(2026, 3, 10, 23, 59, 59);
      final atMidnight = DateTime(2026, 3, 11);
      expect(product.daysUntilExpirationAt(beforeMidnight), 1);
      expect(product.daysUntilExpirationAt(atMidnight), 0);
      expect(product.isExpiredAt(DateTime(2026, 3, 12)), isTrue);
    });

    test('daysUntilFirstExpiry uses the given time', () {
      final product = StockedProduct(
        product: _catalog,
        expiries: [
          ExpiryEntry(quantity: 1, expirationDate: DateTime(2026, 3, 8)),
          ExpiryEntry(quantity: 1, expirationDate: DateTime(2026, 3, 13)),
        ],
      );
      expect(product.daysUntilFirstExpiry(expired: true, now: now), -2);
      expect(product.daysUntilFirstExpiry(expired: false, now: now), 3);
    });

    test('getters read the ambient clock', () {
      final product = _expiringOn(DateTime(2026, 3, 10));
      withClock(Clock.fixed(now), () {
        expect(product.isExpiringToday, isTrue);
        expect(product.daysUntilExpiration, 0);
        expect(product.status, ProductStatus.expiringSoon);
      });
    });
  });
}
