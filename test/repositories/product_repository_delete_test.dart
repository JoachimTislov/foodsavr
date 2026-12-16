import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/repositories/product_repository.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _Firestore extends Mock implements FirebaseFirestore {}

// ignore: subtype_of_sealed_class
class _Collection extends Mock
    implements CollectionReference<Map<String, dynamic>> {}

// ignore: subtype_of_sealed_class
class _Document extends Mock
    implements DocumentReference<Map<String, dynamic>> {}

void main() {
  test('deleting a missing product does not throw', () async {
    final firestore = _Firestore();
    final products = _Collection();
    final document = _Document();
    when(() => firestore.collection('products')).thenReturn(products);
    when(() => products.doc('gone')).thenReturn(document);
    when(document.get).thenThrow(
      FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
    );

    await ProductRepository(
      firestore,
      SyncStatus(Logger(level: Level.off)),
    ).delete('gone');
  });

  test(
    'deleting a product also removes its inventory entries (#346)',
    () async {
      final firestore = FakeFirebaseFirestore();
      final inventory = FakeInventoryApi();
      final stock = OwnedStock(inventory);
      const owner = OwnerId('user');
      const milk = Product(
        id: 'milk',
        name: 'Milk',
        description: '',
        userId: 'user',
      );
      await firestore.collection('products').doc('milk').set(milk.toJson());
      await inventory.addEntry(
        owner,
        product: milk.snapshot,
        quantity: 2,
        operationId: const OperationId('seed-milk'),
        expiryDate: DateTime.utc(2030, 5, 1),
      );
      await inventory.addEntry(
        owner,
        product: const ProductSnapshot(
          productId: ProductId('eggs'),
          name: 'Eggs',
        ),
        quantity: 6,
        operationId: const OperationId('seed-eggs'),
      );

      final repo = ProductRepository(
        firestore,
        SyncStatus(Logger(level: Level.off)),
        entries: inventory,
      );
      await repo.delete('milk');

      final remaining = await stock.list('user', forceRefresh: true);
      expect(remaining.map((p) => p.id), ['eggs']);
    },
  );

  test('deleting a collection with items removes its inventory entries while '
      'preserving shared and other-inventory entries (#346)', () async {
    final firestore = FakeFirebaseFirestore();
    final inventory = FakeInventoryApi();
    const owner = OwnerId('user');

    const milk = Product(
      id: 'milk',
      name: 'Milk',
      description: '',
      userId: 'user',
    );
    const shared = Product(
      id: 'shared',
      name: 'Shared Cheese',
      description: '',
      userId: 'user',
    );
    await firestore.collection('products').doc('milk').set(milk.toJson());
    await firestore.collection('products').doc('shared').set(shared.toJson());
    await firestore.collection('collections').doc('fridge').set({
      'id': 'fridge',
      'name': 'Fridge',
      'userId': 'user',
      'type': 'inventory',
      'productIds': ['milk', 'shared'],
    });
    await firestore.collection('collections').doc('pantry').set({
      'id': 'pantry',
      'name': 'Pantry',
      'userId': 'user',
      'type': 'inventory',
      'productIds': ['shared'],
    });

    // Legacy-backed item only in fridge (no locationId on entry).
    await inventory.addEntry(
      owner,
      product: milk.snapshot,
      quantity: 1,
      operationId: const OperationId('seed-milk'),
    );
    // Inventory-only item (no legacy products doc) stored in fridge.
    await inventory.addEntry(
      owner,
      product: const ProductSnapshot(
        productId: ProductId('scan-only'),
        name: 'Scanned Yogurt',
      ),
      quantity: 2,
      operationId: const OperationId('seed-scan'),
      locationId: 'fridge',
    );
    // Shared item whose entry had locationId: fridge.
    await inventory.addEntry(
      owner,
      product: shared.snapshot,
      quantity: 1,
      operationId: const OperationId('seed-shared'),
      locationId: 'fridge',
    );
    // Item in another inventory.
    await inventory.addEntry(
      owner,
      product: const ProductSnapshot(
        productId: ProductId('oats'),
        name: 'Oats',
      ),
      quantity: 1,
      operationId: const OperationId('seed-oats'),
      locationId: 'pantry',
    );

    final repo = ProductRepository(
      firestore,
      SyncStatus(Logger(level: Level.off)),
      entries: inventory,
    );
    await repo.deleteCollection(
      const Collection(
        id: 'fridge',
        name: 'Fridge',
        userId: 'user',
        productIds: ['milk', 'shared'],
      ),
    );

    final entries = await inventory.listEntries(owner);
    expect(entries.map((e) => e.product.productId.value).toSet(), {
      'shared',
      'oats',
    });
    expect(
      entries
          .singleWhere((e) => e.product.productId.value == 'shared')
          .locationId,
      isNull,
    );
    expect(
      entries
          .singleWhere((e) => e.product.productId.value == 'oats')
          .locationId,
      'pantry',
    );
  });

  test(
    'deleting a collection with a destination moves its inventory entries (#346)',
    () async {
      final firestore = FakeFirebaseFirestore();
      final inventory = FakeInventoryApi();
      const owner = OwnerId('user');

      await firestore.collection('collections').doc('fridge').set({
        'id': 'fridge',
        'name': 'Fridge',
        'userId': 'user',
        'type': 'inventory',
        'productIds': <String>[],
      });
      await firestore.collection('collections').doc('freezer').set({
        'id': 'freezer',
        'name': 'Freezer',
        'userId': 'user',
        'type': 'inventory',
        'productIds': <String>[],
      });
      await inventory.addEntry(
        owner,
        product: const ProductSnapshot(
          productId: ProductId('berries'),
          name: 'Berries',
        ),
        quantity: 3,
        operationId: const OperationId('seed-berries'),
        locationId: 'fridge',
      );

      final repo = ProductRepository(
        firestore,
        SyncStatus(Logger(level: Level.off)),
        entries: inventory,
      );
      await repo.deleteCollection(
        const Collection(
          id: 'fridge',
          name: 'Fridge',
          userId: 'user',
          productIds: [],
        ),
        destinationId: 'freezer',
      );

      final entries = await inventory.listEntries(owner);
      expect(entries, hasLength(1));
      expect(entries.single.locationId, 'freezer');
    },
  );
}
