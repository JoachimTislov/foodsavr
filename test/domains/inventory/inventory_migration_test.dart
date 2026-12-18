import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/inventory/src/firestore_inventory_api.dart';
import 'package:foodsavr/domains/inventory/src/inventory_migration.dart';
import 'package:foodsavr/platform/storage/domain_migration_markers.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

import '../rule_gated_firestore.dart';

const owner = OwnerId('owner-1');
final expirySoon = DateTime.utc(2026, 12, 15);
final expiryLate = DateTime.utc(2026, 12, 20);

Future<void> seedLegacy(FakeFirebaseFirestore firestore) async {
  await firestore.collection('products').doc('milk').set({
    'id': 'milk',
    'name': 'Milk',
    'description': 'From the local farm',
    'userId': owner.value,
    'isGlobal': false,
    'registryType': 'current',
    'category': 'Dairy',
    'barcode': '1234',
    'tags': ['dairy', 'fridge'],
    'nonExpiringQuantity': 2,
    'expiries': [
      {
        'quantity': 1,
        'expirationDate': expirySoon.toIso8601String(),
        'estimated': false,
      },
      {
        'quantity': 3,
        'expirationDate': expiryLate.toIso8601String(),
        'estimated': true,
      },
    ],
    'createdAt': DateTime.utc(2026, 11, 1).toIso8601String(),
    'updatedAt': DateTime.utc(2026, 11, 2).toIso8601String(),
  });
  await firestore.collection('products').doc('bread').set({
    'id': 'bread',
    'name': 'Bread',
    'userId': owner.value,
    'nonExpiringQuantity': 1,
    'expiries': [],
  });
  // Not this owner's, and not personal: both stay out.
  await firestore.collection('products').doc('other-user').set({
    'id': 'other-user',
    'name': 'Someone else',
    'userId': 'owner-2',
    'nonExpiringQuantity': 5,
  });
  await firestore.collection('products').doc('global').set({
    'id': 'global',
    'name': 'Global',
    'userId': 'global',
    'isGlobal': true,
    'nonExpiringQuantity': 5,
  });
  await firestore.collection('collections').doc('fridge').set({
    'id': 'fridge',
    'name': 'Fridge',
    'userId': owner.value,
    'type': 'inventory',
    'productIds': ['milk'],
  });
  await firestore.collection('collections').doc('groceries').set({
    'id': 'groceries',
    'name': 'Groceries',
    'userId': owner.value,
    'type': 'shoppingList',
    'productIds': ['bread'],
    'textItems': {
      'text_1': {'name': 'Soap', 'quantity': 2},
    },
  });
}

void main() {
  test('migrates every batch to its own entry, preserving details', () async {
    final firestore = FakeFirebaseFirestore();
    await seedLegacy(firestore);

    final report = await InventoryLegacyMigration(
      firestore,
    ).migrateOwner(owner);

    expect(report.products, 2);
    expect(report.collections, 1);
    expect(report.entriesWritten, 4);
    expect(report.entriesSkipped, 0);

    final entries = await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('inventory')
        .get();
    final byId = {for (final doc in entries.docs) doc.id: doc.data()};

    // Milk: the undated pool and both expiry batches are independent
    // entries with deterministic ids (#712 AC 1 and AC 4).
    expect(byId.keys, containsAll(['m-milk-x', 'm-milk-0', 'm-milk-1']));
    expect(byId['m-milk-x']!['quantity'], 2);
    expect(byId['m-milk-0']!['quantity'], 1);
    expect(byId['m-milk-0']!['expiryDate'], expirySoon.toIso8601String());
    expect(byId['m-milk-1']!['quantity'], 3);
    expect(byId['m-milk-1']!['expiryDate'], expiryLate.toIso8601String());

    // The details the legacy product carried survive.
    final undated = byId['m-milk-x']!;
    expect(undated['name'], 'Milk');
    expect(undated['ownerId'], owner.value);
    expect(undated['catalogId'], 'milk');
    expect(undated['legacyProductId'], 'milk');
    expect(undated['category'], 'Dairy');
    expect(undated['barcode'], '1234');
    expect(undated['tags'], ['dairy', 'fridge']);
    expect(undated['notes'], 'From the local farm');
    expect(undated['schemaVersion'], 1);

    // The inventory collection membership became the location.
    expect(byId['m-milk-x']!['locationId'], 'fridge');
    expect(byId['m-milk-0']!['locationId'], 'fridge');
    expect(byId['m-bread-x']!['quantity'], 1);
    expect(byId['m-bread-x']!.containsKey('locationId'), false);

    // The shopping list and the other owners' products were not touched.
    expect(byId.keys.every((id) => id.startsWith('m-')), true);
  });

  test('running twice is a strict no-op (#712 AC 4)', () async {
    final firestore = FakeFirebaseFirestore();
    await seedLegacy(firestore);
    final migration = InventoryLegacyMigration(firestore);

    await migration.migrateOwner(owner);
    final second = await migration.migrateOwner(owner);

    expect(second.entriesWritten, 0);
    expect(second.entriesSkipped, 4);
    expect(second.products, 2);

    final entries = await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('inventory')
        .get();
    expect(entries.docs, hasLength(4));
  });

  test('migrated entries are operable through the api', () async {
    final firestore = FakeFirebaseFirestore();
    await seedLegacy(firestore);
    await InventoryLegacyMigration(firestore).migrateOwner(owner);

    final api = FirestoreInventoryApi(firestore);
    final entries = await api.listEntries(owner);
    expect(entries, hasLength(4));

    final dated = entries.firstWhere((e) => e.expiryDate == expirySoon);
    expect(dated.quantity, 1);
    expect(dated.locationId, 'fridge');
    expect(dated.legacyProductId, 'milk');

    final consumed = await api.consumeEntry(
      owner,
      dated.id,
      quantity: 1,
      operationId: const OperationId('consume-migrated'),
    );
    expect(consumed.entries.single.quantity, 0);
    expect((await api.getEntry(owner, dated.id))!.quantity, 0);

    final reverted = await api.revertEffect(
      owner,
      const OperationId('consume-migrated'),
    );
    expect(reverted.reverted, true);
    expect((await api.getEntry(owner, dated.id))!.quantity, 1);
  });

  test(
    'retries migration writes with catalogueId under lagging rules and clears the marker',
    () async {
      final firestore = FakeFirebaseFirestore();
      await seedLegacy(firestore);
      final gated = RuleGatedFirestore(firestore, (op, path, data) {
        if (op == 'set' &&
            path.startsWith('owners/${owner.value}/inventory/') &&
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

      final report = await InventoryLegacyMigration(
        gated,
        store: store,
      ).migrateOwner(owner);

      expect(report.entriesWritten, 4);
      expect(await scope.getBool(DomainMigrationMarkers.catalogPath), isFalse);
      final entries = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('inventory')
          .get();
      expect(entries.docs, hasLength(4));
      for (final doc in entries.docs) {
        expect(doc.data()['catalogueId'], isNotNull);
        expect(doc.data().containsKey('catalogId'), isFalse);
      }
    },
  );
}
