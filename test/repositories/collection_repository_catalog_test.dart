import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/src/firestore_catalog_api.dart';
import 'package:foodsavr/interfaces/i_validator.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/repositories/collection_repository.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/validation/validation_result.dart';
import 'package:logger/logger.dart';

import '../domains/rule_gated_firestore.dart';

class _EmptyCatalogLookup implements CatalogLookupProvider {
  @override
  String get id => 'empty';

  @override
  Future<CatalogLookupOutcome> lookupBarcode(String barcode) async =>
      const CatalogLookupNotFound();

  @override
  Future<CatalogSearchOutcome> search(String query) async =>
      const CatalogSearchEmpty();
}

class _PassThroughValidator implements IValidator<Collection> {
  @override
  ValidationResult validate(Collection instance) => const ValidationResult([]);
}

void main() {
  const userId = 'user-1';
  const owner = OwnerId(userId);
  late FakeFirebaseFirestore firestore;
  late CatalogApi catalog;
  late CollectionRepository repository;
  late CollectionService service;

  setUp(() {
    firestore = FakeFirebaseFirestore();
    catalog = FirestoreCatalogApi.withRegistry(
      firestore,
      CatalogLookupRegistry([_EmptyCatalogLookup()]),
    );
    repository = CollectionRepository(
      firestore,
      SyncStatus(Logger(level: Level.off)),
      catalog: catalog,
    );
    service = CollectionService(
      repository,
      _PassThroughValidator(),
      Logger(level: Level.off),
    );
  });

  test(
    'adds, counts, resolves, updates, and keeps personal catalog products',
    () async {
      final list = await repository.add(
        const Collection(
          id: '',
          name: 'Weekly List',
          userId: userId,
          type: CollectionType.shoppingList,
          productIds: [],
        ),
      );

      final bread = await catalog.savePersonal(
        const CatalogEntry(
          id: '',
          ownerId: owner,
          name: 'Homemade Bread',
          category: 'bakery',
          notes: 'Sourdough loaf',
        ),
      );

      await repository.addProducts(list.id, [bread.id]);

      final updated = (await repository.get(list.id))!;
      expect(updated.productIds, [bread.id]);

      expect(
        await repository.isProductMissingOrUnreadable(
          bread.id,
          ownerId: userId,
        ),
        isFalse,
      );
      expect(await repository.isProductMissingOrUnreadable(bread.id), isFalse);
      expect(
        await repository.isProductMissingOrUnreadable(
          'missing-id',
          ownerId: userId,
        ),
        isTrue,
      );

      final counts = await service.resolveCounts(userId, [updated]);
      expect(counts[list.id], 1);

      final (resolved, products) = await service.loadContents(updated);
      expect(resolved.productIds, [bread.id]);
      expect(products.map((p) => p.id), [bread.id]);
      expect(products.single.name, 'Homemade Bread');
      expect(products.single.description, 'Sourdough loaf');

      // Prune keeps valid personal catalog entries and removes genuinely missing IDs.
      await firestore.collection('collections').doc(list.id).update({
        'productIds': [bread.id, 'missing-id'],
      });
      await repository.pruneMissingProducts(list.id, [bread.id, 'missing-id']);
      expect((await repository.get(list.id))!.productIds, [bread.id]);
    },
  );

  test(
    'creates populated collection and updates membership with personal catalog product',
    () async {
      final jam = await catalog.savePersonal(
        const CatalogEntry(
          id: '',
          ownerId: owner,
          name: 'Strawberry Jam',
          category: 'pantry',
        ),
      );
      final honey = await catalog.savePersonal(
        const CatalogEntry(
          id: '',
          ownerId: owner,
          name: 'Raw Honey',
          category: 'pantry',
        ),
      );

      final created = await repository.add(
        Collection(
          id: '',
          name: 'Groceries',
          userId: userId,
          type: CollectionType.shoppingList,
          productIds: [jam.id],
        ),
      );
      expect(created.productIds, [jam.id]);

      await repository.update(created.copyWith(productIds: [jam.id, honey.id]));
      expect((await repository.get(created.id))!.productIds, [
        jam.id,
        honey.id,
      ]);

      await repository.addCollectionsInBatch([
        Collection(
          id: '',
          name: 'Backup List',
          userId: userId,
          type: CollectionType.shoppingList,
          productIds: [honey.id],
        ),
      ]);
      final all = await repository.getCollections(userId);
      expect(all.where((c) => c.name == 'Backup List').single.productIds, [
        honey.id,
      ]);
    },
  );

  test(
    'rejects missing, global-only, and another owner personal catalog products',
    () async {
      final list = await repository.add(
        const Collection(
          id: '',
          name: 'Groceries',
          userId: userId,
          type: CollectionType.shoppingList,
          productIds: [],
        ),
      );
      final otherUserProduct = await catalog.savePersonal(
        const CatalogEntry(
          id: '',
          ownerId: OwnerId('user-2'),
          name: 'Secret Cereal',
        ),
      );
      await firestore.collection('products').doc('global-milk').set({
        'id': 'global-milk',
        'userId': 'global',
        'name': 'Whole Milk',
        'isGlobal': true,
      });

      for (final badId in ['missing-id', otherUserProduct.id, 'global-milk']) {
        await expectLater(
          repository.addProducts(list.id, [badId]),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('Product $badId is unavailable'),
            ),
          ),
        );
      }
    },
  );

  test('works under #866 lagging rules via catalogue fallback path', () async {
    // Simulate lagging Firestore rules where owners/{uid}/catalog is denied,
    // forcing FirestoreCatalogApi to use owners/{uid}/catalogue, and direct
    // reads of missing legacy products/{id} throw permission-denied.
    final gated = RuleGatedFirestore(firestore, (op, path, data) {
      if (path.contains('/catalog/') ||
          path.endsWith('/catalog') ||
          (op == 'get' && path.startsWith('products/'))) {
        throw FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
        );
      }
    });
    final laggingCatalog = FirestoreCatalogApi.withRegistry(
      gated,
      CatalogLookupRegistry([_EmptyCatalogLookup()]),
    );
    final laggingRepo = CollectionRepository(
      gated,
      SyncStatus(Logger(level: Level.off)),
      catalog: laggingCatalog,
    );
    final laggingService = CollectionService(
      laggingRepo,
      _PassThroughValidator(),
      Logger(level: Level.off),
    );

    final list = await laggingRepo.add(
      const Collection(
        id: '',
        name: 'Lagging List',
        userId: userId,
        type: CollectionType.shoppingList,
        productIds: [],
      ),
    );
    final oat = await laggingCatalog.savePersonal(
      const CatalogEntry(
        id: '',
        ownerId: owner,
        name: 'Rolled Oats',
        category: 'grains',
      ),
    );

    await laggingRepo.addProducts(list.id, [oat.id]);
    final stored = (await laggingRepo.get(list.id))!;
    expect(stored.productIds, [oat.id]);
    expect(
      await laggingRepo.isProductMissingOrUnreadable(oat.id, ownerId: userId),
      isFalse,
    );
    expect(
      await laggingRepo.isProductMissingOrUnreadable(
        'missing-id',
        ownerId: userId,
      ),
      isTrue,
    );

    await firestore.collection('collections').doc(list.id).update({
      'productIds': [oat.id, 'missing-id'],
    });
    await laggingRepo.pruneMissingProducts(list.id, [oat.id, 'missing-id']);
    expect((await laggingRepo.get(list.id))!.productIds, [oat.id]);

    final counts = await laggingService.resolveCounts(userId, [stored]);
    expect(counts[list.id], 1);
    final (_, loaded) = await laggingService.loadContents(stored);
    expect(loaded.map((p) => p.id), [oat.id]);
  });
}
