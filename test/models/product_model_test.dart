import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:core/core.dart' show IngestionSource;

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
        'expiries': [
          {
            'quantity': 1,
            'expirationDate': DateTime(2027, 1, 1).toIso8601String(),
          },
        ],
        'shelfLifeHistory': [3, 4],
        'receiptChain': 'Rema 1000',
        'receiptLineName': 'MELK',
        'receiptMatched': false,
        'receiptRemaining': 1,
      });

      expect(product.id, '1');
      expect(product.name, 'Milk');
      final stored = product.toJson();
      expect(stored.containsKey('nonExpiringQuantity'), isFalse);
      expect(stored.containsKey('expiries'), isFalse);
      expect(stored.containsKey('shelfLifeHistory'), isFalse);
    });

    test('an expiry without unmatched reads as already matched', () {
      final entry = ExpiryEntry.fromJson({
        'quantity': 1,
        'expirationDate': DateTime(2027, 1, 1).toIso8601String(),
        'estimated': true,
      });

      expect(entry.unmatched, isFalse);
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
        'expiries',
        'nonExpiringQuantity',
        'shelfLifeHistory',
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
}
