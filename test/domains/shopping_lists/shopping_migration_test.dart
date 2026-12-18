import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/shopping_lists/src/firestore_shopping_lists_api.dart';
import 'package:foodsavr/domains/shopping_lists/src/shopping_migration.dart';
import 'package:foodsavr/platform/storage/domain_migration_markers.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

import '../rule_gated_firestore.dart';

const owner = OwnerId('owner-1');

Future<void> seedLegacy(FakeFirebaseFirestore firestore) async {
  await firestore.collection('products').doc('milk').set({
    'id': 'milk',
    'name': 'Milk',
    'userId': owner.value,
    'barcode': '1234',
    'category': 'Dairy',
  });
  await firestore.collection('collections').doc('groceries').set({
    'id': 'groceries',
    'name': 'Groceries',
    'userId': owner.value,
    'type': 'shoppingList',
    'productIds': ['milk', 'milk', 'bread'],
    'textItems': {
      'text_1': {'name': 'Hand soap', 'quantity': 2},
      'text_2': {'name': 'Sponges', 'quantity': 1},
    },
  });
  await firestore.collection('collections').doc('fridge').set({
    'id': 'fridge',
    'name': 'Fridge',
    'userId': owner.value,
    'type': 'inventory',
    'productIds': ['milk'],
  });
  await firestore.collection('collections').doc('theirs').set({
    'id': 'theirs',
    'name': 'Theirs',
    'userId': 'owner-2',
    'type': 'shoppingList',
    'productIds': ['milk'],
  });
}

void main() {
  test(
    'migrates product and free-text items of every list (#712 AC 4)',
    () async {
      final firestore = FakeFirebaseFirestore();
      await seedLegacy(firestore);

      final report = await ShoppingLegacyMigration(
        firestore,
      ).migrateOwner(owner);

      expect(report.collections, 1);
      expect(report.textEntries, 2);
      expect(report.entriesWritten, 4);
      expect(report.entriesSkipped, 0);

      final entries = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('shopping')
          .get();
      final byId = {for (final doc in entries.docs) doc.id: doc.data()};

      // The duplicate legacy product id became one entry; the missing
      // product reference still became an entry with the id as its name.
      expect(byId.keys, containsAll(['s-groceries-milk', 's-groceries-bread']));
      final milk = byId['s-groceries-milk']!;
      expect(milk['listId'], 'groceries');
      expect(milk['name'], 'Milk');
      expect(milk['quantity'], 1);
      expect(milk['checked'], false);
      expect(milk['schemaVersion'], FirestoreShoppingListsApi.schemaVersion);
      expect(milk['catalogId'], 'milk');
      expect(milk['legacyProductId'], 'milk');
      expect(milk['barcode'], '1234');
      expect(milk['category'], 'Dairy');

      // Free-text items carry their typed names and quantities, with no
      // catalog provenance.
      final soap = byId['s-groceries-text_1']!;
      expect(soap['name'], 'Hand soap');
      expect(soap['quantity'], 2);
      expect(soap['legacyTextItemId'], 'text_1');
      expect(soap.containsKey('catalogId'), false);
      final sponges = byId['s-groceries-text_2']!;
      expect(sponges['name'], 'Sponges');

      // The inventory collection and the other owner's list were not touched.
      expect(byId.keys.every((id) => id.startsWith('s-groceries-')), true);
    },
  );

  test('running twice is a strict no-op (#712 AC 4)', () async {
    final firestore = FakeFirebaseFirestore();
    await seedLegacy(firestore);
    final migration = ShoppingLegacyMigration(firestore);

    await migration.migrateOwner(owner);
    final second = await migration.migrateOwner(owner);

    expect(second.entriesWritten, 0);
    expect(second.entriesSkipped, 4);
    final entries = await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('shopping')
        .get();
    expect(entries.docs, hasLength(4));
  });

  test('migrated entries are operable through the api', () async {
    final firestore = FakeFirebaseFirestore();
    await seedLegacy(firestore);
    await ShoppingLegacyMigration(firestore).migrateOwner(owner);

    final shopping = FirestoreShoppingListsApi(firestore, FakeInventoryApi());
    final list = await shopping.listEntries(owner, listId: 'groceries');
    expect(list, hasLength(4));

    final soap = list.firstWhere((e) => e.legacyTextItemId == 'text_1');
    expect(soap.product.name, 'Hand soap');
    expect(soap.product.productId.value.startsWith('text:'), true);
    expect(soap.quantity, 2);
  });

  test(
    'retries migration writes with catalogueId under lagging rules and clears the marker',
    () async {
      final firestore = FakeFirebaseFirestore();
      await seedLegacy(firestore);
      final gated = RuleGatedFirestore(firestore, (op, path, data) {
        if (op == 'set' &&
            path.startsWith('owners/${owner.value}/shopping/') &&
            data != null &&
            data.containsKey('catalogId')) {
          throw FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          );
        }
      });
      final store = InMemoryLocalKeyValueStore();
      final scope = store.scopeForOwner(
        DomainMigrationMarkers.ownerScope,
        owner,
      );
      await scope.setBool(DomainMigrationMarkers.catalogPath, true);

      final report = await ShoppingLegacyMigration(
        gated,
        store: store,
      ).migrateOwner(owner);

      expect(report.entriesWritten, 4);
      expect(await scope.getBool(DomainMigrationMarkers.catalogPath), isFalse);
      final entries = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('shopping')
          .get();
      final byId = {for (final doc in entries.docs) doc.id: doc.data()};
      expect(byId['s-groceries-milk']!['catalogueId'], 'milk');
      expect(byId['s-groceries-milk']!.containsKey('catalogId'), isFalse);
      expect(byId['s-groceries-text_1']!.containsKey('catalogId'), isFalse);
      expect(byId['s-groceries-text_1']!.containsKey('catalogueId'), isFalse);
    },
  );
}
