import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_command.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/inventory/src/firestore_inventory_api.dart';
import 'package:foodsavr/models/product_model.dart';

const owner = OwnerId('owner-1');
const milk = ProductSnapshot(productId: ProductId('milk'), name: 'Milk');
final occurredAt = DateTime.utc(2026, 12, 9);

AddStockCommand addStock(String operation, double quantity) => AddStockCommand(
  operationId: OperationId(operation),
  ownerId: owner,
  lines: [StockLine(product: milk, quantity: quantity)],
  occurredAt: occurredAt,
);

void main() {
  late FakeFirebaseFirestore firestore;
  late FirestoreInventoryApi api;

  setUp(() {
    firestore = FakeFirebaseFirestore();
    api = FirestoreInventoryApi(firestore);
  });

  test('records the effect in the owner ledger with its lines', () async {
    await api.applyStock(addStock('op-1', 4));

    final effect = await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('effects')
        .doc('op-1')
        .get();
    expect(effect.exists, true);
    expect(effect.data()!['id'], 'op-1');
    expect(effect.data()!['ownerId'], owner.value);
    expect(effect.data()!['operationId'], 'op-1');
    expect(effect.data()!['kind'], 'add');
    expect(effect.data()!['quantity'], 4);
    expect(effect.data()!['appliedAt'], isA<Timestamp>());
    expect(effect.data()!['lines'], [
      {'productId': 'milk', 'quantity': 4},
    ]);
    expect(effect.data()!['revertedAt'], isNull);
  });

  test(
    'creates and updates a legacy Product.fromJson-compatible document',
    () async {
      await api.applyStock(addStock('op-1', 4));

      final createdSnap = await firestore
          .collection('products')
          .doc('milk')
          .get();
      expect(createdSnap.exists, true);
      final createdData = createdSnap.data()!;
      expect(createdData['createdAt'], isA<String>());
      expect(createdData['updatedAt'], isA<String>());

      final createdProduct = Product.fromJson(createdData);
      expect(createdProduct.id, 'milk');
      expect(createdProduct.name, 'Milk');
      expect(createdProduct.userId, owner.value);
      expect(createdProduct.description, '');
      expect(createdProduct.nonExpiringQuantity, 4);
      expect(createdProduct.expiries, isEmpty);
      expect(createdProduct.isGlobal, false);
      expect(createdProduct.registryType, 'current');
      expect(createdProduct.tags, isEmpty);
      expect(createdProduct.createdAt, isNotNull);
      expect(createdProduct.updatedAt, isNotNull);

      // Update branch must also keep timestamps in ISO-8601 string format.
      await api.applyStock(addStock('op-2', 3));
      final updatedSnap = await firestore
          .collection('products')
          .doc('milk')
          .get();
      expect(updatedSnap.data()!['updatedAt'], isA<String>());
      final updatedProduct = Product.fromJson(updatedSnap.data()!);
      expect(updatedProduct.nonExpiringQuantity, 7);
      expect(updatedProduct.updatedAt, isNotNull);
    },
  );

  test(
    'rejects fractional quantities before writing to integer-only legacy products',
    () async {
      await expectLater(
        api.applyStock(addStock('frac-1', 1.5)),
        throwsArgumentError,
      );

      final product = await firestore.collection('products').doc('milk').get();
      expect(product.exists, false);
      final effect = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('effects')
          .doc('frac-1')
          .get();
      expect(effect.exists, false);
    },
  );

  test('consume takes the undated pool and then the latest expiries', () async {
    await firestore.collection('products').doc('milk').set({
      'id': 'milk',
      'name': 'Milk',
      'userId': owner.value,
      'nonExpiringQuantity': 1,
      'expiries': [
        {
          'quantity': 2,
          'expirationDate': DateTime(2026, 12, 15).toUtc().toIso8601String(),
          'estimated': false,
        },
        {
          'quantity': 3,
          'expirationDate': DateTime(2026, 12, 20).toUtc().toIso8601String(),
          'estimated': true,
        },
      ],
    });

    final consumed = await api.applyStock(
      ConsumeStockCommand(
        operationId: OperationId('take'),
        ownerId: owner,
        lines: [const StockLine(product: milk, quantity: 4)],
        occurredAt: occurredAt,
      ),
    );
    expect(consumed.entries.single.quantity, 2);

    final product = (await firestore.collection('products').doc('milk').get())
        .data()!;
    expect(product['nonExpiringQuantity'], 0);
    // The undated unit and the latest-expiring entry are gone; the entry
    // that expires first keeps its units.
    expect(product['expiries'], [
      {
        'quantity': 2,
        'expirationDate': DateTime(2026, 12, 15).toUtc().toIso8601String(),
        'estimated': false,
      },
    ]);
  });

  test(
    'revert marks the effect reverted once and keeps its core fields',
    () async {
      await api.applyStock(addStock('op-1', 4));

      final reverted = await api.revertEffect(owner, OperationId('op-1'));
      expect(reverted.reverted, true);
      expect(reverted.shortfall, 0);

      final effect = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('effects')
          .doc('op-1')
          .get();
      expect(effect.data()!['revertedAt'], isA<Timestamp>());
      expect(effect.data()!['revertShortfall'], 0);
      // The core fields of the effect never change.
      expect(effect.data()!['kind'], 'add');
      expect(effect.data()!['quantity'], 4);
      expect(effect.data()!['lines'], [
        {'productId': 'milk', 'quantity': 4},
      ]);

      expect(
        (await firestore.collection('products').doc('milk').get())
            .data()!['nonExpiringQuantity'],
        0,
      );

      final again = await api.revertEffect(owner, OperationId('op-1'));
      expect(again.reverted, false);
    },
  );

  test(
    'revert rejects malformed ledger lines without marking the effect reverted',
    () async {
      await api.applyStock(addStock('seed', 4));
      final effectRef = firestore
          .collection('owners')
          .doc(owner.value)
          .collection('effects')
          .doc('bad-effect');
      await effectRef.set({
        'id': 'bad-effect',
        'ownerId': owner.value,
        'operationId': 'bad-effect',
        'kind': 'add',
        'appliedAt': Timestamp.now(),
        'quantity': 3,
        'lines': [
          {'productId': 'milk', 'quantity': 'three'},
        ],
      });

      await expectLater(
        api.revertEffect(owner, const OperationId('bad-effect')),
        throwsFormatException,
      );

      final effect = await effectRef.get();
      expect(effect.data()!['revertedAt'], isNull);
      expect(
        (await firestore.collection('products').doc('milk').get())
            .data()!['nonExpiringQuantity'],
        4,
      );
    },
  );
}
