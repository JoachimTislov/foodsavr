import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/src/firestore_catalog_api.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/repositories/collection_repository.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:logger/logger.dart';

import '../domains/rule_gated_firestore.dart';
import '../support/catalog_stubs.dart';

const _userId = 'user-1';
const _owner = OwnerId(_userId);

class _Stack {
  _Stack._(this.firestore, this.catalog, this.repository, this.service);

  factory _Stack.standard() {
    final firestore = FakeFirebaseFirestore();
    final (catalog, repository, service) = _wire(firestore);
    return _Stack._(firestore, catalog, repository, service);
  }

  factory _Stack.lagging() {
    final firestore = FakeFirebaseFirestore();
    final gated = RuleGatedFirestore(
      firestore,
      _denyLaggingCatalogAndMissingProducts,
    );
    final (catalog, repository, service) = _wire(gated);
    return _Stack._(firestore, catalog, repository, service);
  }

  static (CatalogApi, CollectionRepository, CollectionService) _wire(
    FirebaseFirestore firestore,
  ) {
    final logger = Logger(level: Level.off);
    final catalog = FirestoreCatalogApi.withRegistry(
      firestore,
      CatalogLookupRegistry([EmptyCatalogLookup()]),
    );
    final repository = CollectionRepository(
      firestore,
      SyncStatus(logger),
      catalog: catalog,
    );
    final service = CollectionService(
      repository,
      PassThroughCollectionValidator(),
      logger,
    );
    return (catalog, repository, service);
  }

  final FakeFirebaseFirestore firestore;
  final CatalogApi catalog;
  final CollectionRepository repository;
  final CollectionService service;

  Future<Collection> createList(
    String name, {
    List<String> productIds = const [],
  }) => repository.add(
    Collection(
      id: '',
      name: name,
      userId: _userId,
      type: CollectionType.shoppingList,
      productIds: productIds,
    ),
  );

  Future<CatalogEntry> createProduct(
    String name, {
    String? category,
    String? notes,
    OwnerId owner = _owner,
  }) => catalog.savePersonal(
    CatalogEntry(
      id: '',
      ownerId: owner,
      name: name,
      category: category,
      notes: notes,
    ),
  );
}

bool _isCatalogPathDenied(String path) =>
    path.contains('/catalog/') || path.endsWith('/catalog');

bool _isLegacyProductGetDenied(String op, String path) =>
    op == 'get' && path.startsWith('products/');

void _denyLaggingCatalogAndMissingProducts(
  String op,
  String path,
  Map<String, dynamic>? data,
) {
  if (_isCatalogPathDenied(path) || _isLegacyProductGetDenied(op, path)) {
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'permission-denied',
    );
  }
}

Future<void> _addsCountsResolvesAndKeepsPersonalCatalogProducts(
  _Stack stack,
) async {
  final list = await stack.createList('Weekly List');
  final bread = await stack.createProduct(
    'Homemade Bread',
    category: 'bakery',
    notes: 'Sourdough loaf',
  );

  await stack.repository.addProducts(list.id, [bread.id]);

  final updated = (await stack.repository.get(list.id))!;
  expect(updated.productIds, [bread.id]);
  expect(
    await stack.repository.isProductMissingOrUnreadable(
      bread.id,
      ownerId: _userId,
    ),
    isFalse,
  );
  expect(
    await stack.repository.isProductMissingOrUnreadable(bread.id),
    isFalse,
  );
  expect(
    await stack.repository.isProductMissingOrUnreadable(
      'missing-id',
      ownerId: _userId,
    ),
    isTrue,
  );

  final counts = await stack.service.resolveCounts(_userId, [updated]);
  expect(counts[list.id], 1);

  final (resolved, products) = await stack.service.loadContents(updated);
  expect(resolved.productIds, [bread.id]);
  expect(products.map((p) => p.id), [bread.id]);
  expect(products.single.name, 'Homemade Bread');
  expect(products.single.description, 'Sourdough loaf');

  // Prune keeps valid personal catalog entries and removes genuinely missing IDs.
  await stack.firestore.collection('collections').doc(list.id).update({
    'productIds': [bread.id, 'missing-id'],
  });
  await stack.repository.pruneMissingProducts(list.id, [
    bread.id,
    'missing-id',
  ]);
  expect((await stack.repository.get(list.id))!.productIds, [bread.id]);
}

Future<void> _createsPopulatedCollectionAndUpdatesMembership(
  _Stack stack,
) async {
  final jam = await stack.createProduct('Strawberry Jam', category: 'pantry');
  final honey = await stack.createProduct('Raw Honey', category: 'pantry');

  final created = await stack.createList('Groceries', productIds: [jam.id]);
  expect(created.productIds, [jam.id]);

  await stack.repository.update(
    created.copyWith(productIds: [jam.id, honey.id]),
  );
  expect((await stack.repository.get(created.id))!.productIds, [
    jam.id,
    honey.id,
  ]);

  await stack.repository.addCollectionsInBatch([
    Collection(
      id: '',
      name: 'Backup List',
      userId: _userId,
      type: CollectionType.shoppingList,
      productIds: [honey.id],
    ),
  ]);
  final all = await stack.repository.getCollections(_userId);
  expect(all.where((c) => c.name == 'Backup List').single.productIds, [
    honey.id,
  ]);
}

Future<void> _rejectsUnavailableProducts(_Stack stack) async {
  final list = await stack.createList('Groceries');
  final otherUserProduct = await stack.createProduct(
    'Secret Cereal',
    owner: const OwnerId('user-2'),
  );
  await stack.firestore.collection('products').doc('global-milk').set({
    'id': 'global-milk',
    'userId': 'global',
    'name': 'Whole Milk',
    'isGlobal': true,
  });

  for (final badId in ['missing-id', otherUserProduct.id, 'global-milk']) {
    await expectLater(
      stack.repository.addProducts(list.id, [badId]),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Product $badId is unavailable'),
        ),
      ),
    );
  }
}

Future<void> _worksUnderLaggingRules(_Stack stack) async {
  // owners/{uid}/catalog is denied, forcing the catalogue fallback, and direct
  // reads of missing legacy products/{id} throw permission-denied.
  final list = await stack.createList('Lagging List');
  final oat = await stack.createProduct('Rolled Oats', category: 'grains');

  await stack.repository.addProducts(list.id, [oat.id]);
  final stored = (await stack.repository.get(list.id))!;
  expect(stored.productIds, [oat.id]);
  expect(
    await stack.repository.isProductMissingOrUnreadable(
      oat.id,
      ownerId: _userId,
    ),
    isFalse,
  );
  expect(
    await stack.repository.isProductMissingOrUnreadable(
      'missing-id',
      ownerId: _userId,
    ),
    isTrue,
  );

  await stack.firestore.collection('collections').doc(list.id).update({
    'productIds': [oat.id, 'missing-id'],
  });
  await stack.repository.pruneMissingProducts(list.id, [oat.id, 'missing-id']);
  expect((await stack.repository.get(list.id))!.productIds, [oat.id]);

  final counts = await stack.service.resolveCounts(_userId, [stored]);
  expect(counts[list.id], 1);
  final (_, loaded) = await stack.service.loadContents(stored);
  expect(loaded.map((p) => p.id), [oat.id]);
}

void main() {
  late _Stack stack;
  setUp(() => stack = _Stack.standard());

  test(
    'adds, counts, resolves, updates, and keeps personal catalog products',
    () => _addsCountsResolvesAndKeepsPersonalCatalogProducts(stack),
  );
  test(
    'creates populated collection and updates membership with personal catalog product',
    () => _createsPopulatedCollectionAndUpdatesMembership(stack),
  );
  test(
    'rejects missing, global-only, and another owner personal catalog products',
    () => _rejectsUnavailableProducts(stack),
  );
  test(
    'works under #866 lagging rules via catalogue fallback path',
    () => _worksUnderLaggingRules(_Stack.lagging()),
  );
}
