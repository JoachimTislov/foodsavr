import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:foodsavr/constants/stock_status.dart';
import 'package:core/core.dart' show IngestionSource;

Product _expiringIn(int days) {
  final now = DateTime.now();
  return Product(
    id: '1',
    name: 'Milk',
    description: '',
    userId: 'user-1',
    expiries: [
      ExpiryEntry(
        quantity: 1,
        expirationDate: DateTime(now.year, now.month, now.day + days),
      ),
    ],
  );
}

void main() {
  group('Product serialization', () {
    test('preserves registryType and mappedFromProductId', () {
      final product = Product(
        id: '1',
        name: 'Milk',
        description: 'Dairy milk',
        userId: 'user-1',
        registryType: 'current',
        mappedFromProductId: '42',
      );

      final json = product.toJson();
      final parsed = Product.fromJson(json);

      expect(parsed.registryType, 'current');
      expect(parsed.mappedFromProductId, '42');
    });
  });

  group('Product lifecycle and purchase metadata', () {
    test('a document written before the fields existed still loads', () {
      final product = Product.fromJson({
        'id': '1',
        'name': 'Milk',
        'description': '',
        'userId': 'user-1',
      });

      expect(product.createdAt, isNull);
      expect(product.updatedAt, isNull);
      expect(product.source, isNull);
      expect(product.purchasedAt, isNull);
      expect(product.price, isNull);
      expect(product.currency, isNull);
      expect(product.store, isNull);
    });

    test('a document with the removed receipt-line keys still loads (S4)', () {
      // Receipt-line state left `Product` for the session-only
      // IntakeReceiptLineTracker; freezed ignores the keys, so every
      // document written before the change deserializes cleanly.
      final product = Product.fromJson({
        'id': '1',
        'name': 'Milk',
        'description': '',
        'userId': 'user-1',
        'nonExpiringQuantity': 2,
        'receiptChain': 'Rema 1000',
        'receiptLineName': 'MELK',
        'receiptMatched': false,
        'receiptRemaining': 1,
      });

      expect(product.id, '1');
      expect(product.name, 'Milk');
      expect(product.nonExpiringQuantity, 2);
      expect(product.expiries, isEmpty);
    });

    test('an expiry without unmatched reads as already matched', () {
      final product = Product.fromJson({
        'id': '1',
        'name': 'Milk',
        'description': '',
        'userId': 'user-1',
        'expiries': [
          {
            'quantity': 1,
            'expirationDate': DateTime(2027, 1, 1).toIso8601String(),
            'estimated': true,
          },
        ],
      });

      expect(product.expiries.single.unmatched, isFalse);
    });

    test('unset fields are left out of the stored document', () {
      const product = Product(
        id: '1',
        name: 'Milk',
        description: '',
        userId: 'user-1',
      );

      final json = product.toJson();

      for (final field in [
        'createdAt',
        'updatedAt',
        'source',
        'purchasedAt',
        'price',
        'currency',
        'store',
      ]) {
        expect(json.containsKey(field), isFalse, reason: field);
      }
    });

    test('every field round-trips through JSON', () {
      final product = Product(
        id: '1',
        name: 'Milk',
        description: '',
        userId: 'user-1',
        createdAt: DateTime.utc(2026, 12, 1, 9),
        updatedAt: DateTime.utc(2026, 12, 2, 10),
        source: IngestionSource.receipt,
        purchasedAt: DateTime.utc(2026, 11, 30, 17, 45),
        price: 24.9,
        currency: 'NOK',
        store: const PurchaseStore(name: 'Rema 1000 Lade', id: '1234'),
      );

      final json = jsonDecode(jsonEncode(product.toJson()));
      final parsed = Product.fromJson(json as Map<String, Object?>);

      expect(parsed, product);
      expect(json['source'], 'receipt');
      expect(json['createdAt'], '2026-12-01T09:00:00.000Z');
      expect(json['store'], {'name': 'Rema 1000 Lade', 'id': '1234'});
    });

    test('a store without an id stores only its name', () {
      expect(const PurchaseStore(name: 'Kiwi').toJson(), {'name': 'Kiwi'});
    });

    test('a source this version does not know reads as unknown', () {
      final product = Product.fromJson({
        'id': '1',
        'name': 'Milk',
        'description': '',
        'userId': 'user-1',
        'source': 'smartFridge',
      });

      expect(product.source, isNull);
    });
  });

  group('Product purchase metadata validation', () {
    final validator = ProductModelValidator();
    const base = Product(id: '1', name: 'Milk', description: '', userId: 'u');

    List<String> invalidFields(Product product) => [
      for (final error in validator.validate(product).errors) error.field,
    ];

    test('a unit price with an ISO 4217 currency is valid', () {
      expect(invalidFields(base.copyWith(price: 24.9, currency: 'NOK')), []);
      expect(invalidFields(base.copyWith(price: 0, currency: 'EUR')), []);
    });

    test('a negative or non-finite price is rejected', () {
      expect(invalidFields(base.copyWith(price: -1, currency: 'NOK')), [
        'price',
      ]);
      expect(invalidFields(base.copyWith(price: double.nan, currency: 'NOK')), [
        'price',
      ]);
    });

    test('a price needs a currency', () {
      expect(invalidFields(base.copyWith(price: 24.9)), ['currency']);
    });

    test('a currency is three upper-case letters', () {
      for (final code in ['nok', 'NO', 'NOKK', 'kr']) {
        expect(invalidFields(base.copyWith(price: 1, currency: code)), [
          'currency',
        ], reason: code);
      }
    });

    test('a store needs a name', () {
      expect(
        invalidFields(base.copyWith(store: const PurchaseStore(name: ' '))),
        ['store.name'],
      );
    });
  });

  group('Product expiring-soon window', () {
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

  group('Product expiry at a fixed date', () {
    final now = DateTime(2026, 3, 10, 12);

    Product expiringOn(DateTime date) => Product(
      id: '1',
      name: 'Milk',
      description: '',
      userId: 'user-1',
      expiries: [ExpiryEntry(quantity: 1, expirationDate: date)],
    );

    test('a date before today is expired', () {
      final product = expiringOn(DateTime(2026, 3, 9));
      expect(product.isExpiredAt(now), isTrue);
      expect(product.daysUntilExpirationAt(now), -1);
      expect(product.statusWithin(6, now: now), ProductStatus.expired);
    });

    test('today is expiring today, not expired', () {
      final product = expiringOn(DateTime(2026, 3, 10));
      expect(product.isExpiredAt(now), isFalse);
      expect(product.isExpiringTodayAt(now), isTrue);
      expect(product.daysUntilExpirationAt(now), 0);
      expect(product.statusWithin(6, now: now), ProductStatus.expiringSoon);
    });

    test('inside the window is expiring soon', () {
      final product = expiringOn(DateTime(2026, 3, 16));
      expect(product.isExpiringSoonWithin(6, now: now), isTrue);
      expect(product.statusWithin(6, now: now), ProductStatus.expiringSoon);
    });

    test('beyond the window is fresh', () {
      final product = expiringOn(DateTime(2026, 3, 17));
      expect(product.isExpiringSoonWithin(6, now: now), isFalse);
      expect(product.statusWithin(6, now: now), ProductStatus.fresh);
    });

    test('the calendar day changes at midnight', () {
      final product = expiringOn(DateTime(2026, 3, 11));
      final beforeMidnight = DateTime(2026, 3, 10, 23, 59, 59);
      final atMidnight = DateTime(2026, 3, 11);
      expect(product.daysUntilExpirationAt(beforeMidnight), 1);
      expect(product.daysUntilExpirationAt(atMidnight), 0);
      expect(product.isExpiredAt(DateTime(2026, 3, 12)), isTrue);
    });

    test('daysUntilFirstExpiry uses the given time', () {
      final product = expiringOn(
        DateTime(2026, 3, 8),
      ).withExpiry(DateTime(2026, 3, 13));
      expect(product.daysUntilFirstExpiry(expired: true, now: now), -2);
      expect(product.daysUntilFirstExpiry(expired: false, now: now), 3);
    });

    test('getters read the ambient clock', () {
      final product = expiringOn(DateTime(2026, 3, 10));
      withClock(Clock.fixed(now), () {
        expect(product.isExpiringToday, isTrue);
        expect(product.daysUntilExpiration, 0);
        expect(product.status, ProductStatus.expiringSoon);
      });
    });
  });
}
