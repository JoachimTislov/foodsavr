import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/repositories/bulk_items_repository.dart';
import 'package:foodsavr/repositories/product_repository.dart';
import 'package:foodsavr/services/bulk_items_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:logger/logger.dart';

void main() {
  group('revertImport inventory cleanup (#668)', () {
    test(
      'revertImport deletes inventory entries and invalidates OwnedStock cache',
      () async {
        final firestore = FakeFirebaseFirestore();
        final inventory = FakeInventoryApi();
        final stock = OwnedStock(inventory);
        const owner = OwnerId('user');

        const imported = Product(
          id: 'imported-milk',
          name: 'Imported Milk',
          description: '',
          userId: 'user',
        );
        const kept = Product(
          id: 'kept-bread',
          name: 'Kept Bread',
          description: '',
          userId: 'user',
        );
        await firestore
            .collection('products')
            .doc(imported.id)
            .set(imported.toJson());
        await firestore.collection('products').doc(kept.id).set(kept.toJson());

        await inventory.addEntry(
          owner,
          product: imported.snapshot,
          quantity: 2,
          operationId: const OperationId('receipt-1'),
          expiryDate: DateTime.utc(2030, 3, 1),
        );
        await inventory.addEntry(
          owner,
          product: const ProductSnapshot(
            productId: ProductId('kept-bread'),
            name: 'Kept Bread',
          ),
          quantity: 1,
          operationId: const OperationId('manual-1'),
        );

        // Warm OwnedStock cache before revert.
        final before = await stock.list('user');
        expect(before.map((p) => p.id), ['imported-milk', 'kept-bread']);

        final repo = ProductRepository(
          firestore,
          SyncStatus(Logger(level: Level.off)),
          entries: inventory,
        );
        final service = ProductService(
          repo,
          ProductModelValidator(),
          Logger(level: Level.off),
          inventory: inventory,
          entries: inventory,
          stock: stock,
        );

        await service.revertImport('user', 'receipt:rema:1', [imported.id]);

        final entries = await inventory.listEntries(owner);
        expect(entries.map((e) => e.product.productId.value), ['kept-bread']);
        expect(stock.peek('user'), isNull);
        final after = await stock.list('user');
        expect(after.map((p) => p.id), ['kept-bread']);
      },
    );
  });

  group('bulk delete and move inventory entries (#350)', () {
    test(
      'bulk delete removes legacy and inventory-only entries with deduplicated count '
      'and undo restores them exactly',
      () async {
        final firestore = FakeFirebaseFirestore();
        final inventory = FakeInventoryApi();
        final stock = OwnedStock(inventory);
        final sync = SyncStatus(Logger(level: Level.off));
        const owner = OwnerId('user');

        const milk = Product(
          id: 'milk',
          name: 'Milk',
          description: '',
          userId: 'user',
        );
        await firestore.collection('products').doc('milk').set(milk.toJson());
        await firestore.collection('collections').doc('fridge').set({
          'id': 'fridge',
          'name': 'Fridge',
          'userId': 'user',
          'type': 'inventory',
          'productIds': ['milk'],
        });

        // Legacy-backed product with two dated batches.
        final milkBatch1 = await inventory.addEntry(
          owner,
          product: milk.snapshot,
          quantity: 1,
          operationId: const OperationId('milk-1'),
          expiryDate: DateTime.utc(2030, 1, 10),
          estimated: true,
          locationId: 'fridge',
        );
        final milkBatch2 = await inventory.addEntry(
          owner,
          product: milk.snapshot,
          quantity: 2,
          operationId: const OperationId('milk-2'),
          expiryDate: DateTime.utc(2030, 2, 10),
          locationId: 'fridge',
        );
        // Inventory-only product (no legacy products doc).
        final yogurtEntry = await inventory.addEntry(
          owner,
          product: const ProductSnapshot(
            productId: ProductId('yogurt'),
            name: 'Yogurt',
          ),
          quantity: 3,
          operationId: const OperationId('yogurt-1'),
          expiryDate: DateTime.utc(2030, 1, 20),
          locationId: 'fridge',
        );
        // Unselected product must remain untouched.
        await inventory.addEntry(
          owner,
          product: const ProductSnapshot(
            productId: ProductId('eggs'),
            name: 'Eggs',
          ),
          quantity: 6,
          operationId: const OperationId('eggs-1'),
          locationId: 'fridge',
        );

        // Warm OwnedStock cache.
        expect((await stock.list('user')).map((p) => p.id).toSet(), {
          'milk',
          'yogurt',
          'eggs',
        });

        final bulkRepo = BulkItemsRepository(
          firestore,
          sync,
          entries: inventory,
        );
        final productRepo = ProductRepository(
          firestore,
          sync,
          entries: inventory,
        );
        final productService = ProductService(
          productRepo,
          ProductModelValidator(),
          Logger(level: Level.off),
          inventory: inventory,
          entries: inventory,
          stock: stock,
        );
        final bulkService = BulkItemsService(
          bulkRepo,
          productService,
          Logger(level: Level.off),
          stock: stock,
        );

        final deletion = await bulkService.delete('user', {'milk', 'yogurt'});
        expect(deletion.count, 2);
        expect(stock.peek('user'), isNull);
        expect((await stock.list('user')).map((p) => p.id), ['eggs']);

        await deletion.undo();

        final restoredEntries = await inventory.listEntries(owner);
        expect(
          restoredEntries.map((e) => e.id).toSet(),
          containsAll([milkBatch1.id, milkBatch2.id, yogurtEntry.id]),
        );
        final restoredBatch1 = restoredEntries.singleWhere(
          (e) => e.id == milkBatch1.id,
        );
        expect(restoredBatch1.quantity, 1);
        expect(restoredBatch1.expiryDate, DateTime.utc(2030, 1, 10));
        expect(restoredBatch1.estimated, isTrue);
        expect(restoredBatch1.locationId, 'fridge');

        final afterUndo = await stock.list('user');
        expect(afterUndo.map((p) => p.id).toSet(), {'milk', 'yogurt', 'eggs'});
      },
    );

    test(
      'bulk move updates inventory entry locationId and undo restores it',
      () async {
        final firestore = FakeFirebaseFirestore();
        final inventory = FakeInventoryApi();
        final sync = SyncStatus(Logger(level: Level.off));
        const owner = OwnerId('user');

        await firestore.collection('collections').doc('fridge').set({
          'id': 'fridge',
          'name': 'Fridge',
          'userId': 'user',
          'type': 'inventory',
          'productIds': ['yogurt'],
        });
        await firestore.collection('collections').doc('pantry').set({
          'id': 'pantry',
          'name': 'Pantry',
          'userId': 'user',
          'type': 'inventory',
          'productIds': <String>[],
        });
        await inventory.addEntry(
          owner,
          product: const ProductSnapshot(
            productId: ProductId('yogurt'),
            name: 'Yogurt',
          ),
          quantity: 1,
          operationId: const OperationId('yogurt-1'),
          locationId: 'fridge',
        );

        final bulkRepo = BulkItemsRepository(
          firestore,
          sync,
          entries: inventory,
        );
        final undo = await bulkRepo.move(
          'user',
          {'yogurt'},
          fromId: 'fridge',
          toId: 'pantry',
        );
        expect(
          (await inventory.listEntries(owner)).single.locationId,
          'pantry',
        );

        await undo();
        expect(
          (await inventory.listEntries(owner)).single.locationId,
          'fridge',
        );
      },
    );
  });
}
