import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/src/catalog_path_migration.dart';

const owner = OwnerId('owner-1');

void main() {
  test(
    'copies legacy catalogue docs into catalog and deletes the source',
    () async {
      final firestore = FakeFirebaseFirestore();
      await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('catalogue')
          .doc('milk')
          .set({
            'id': 'milk',
            'ownerId': owner.value,
            'name': 'Milk',
            'schemaVersion': 1,
          });
      await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('catalogue')
          .doc('bread')
          .set({
            'id': 'bread',
            'ownerId': owner.value,
            'name': 'Bread',
            'schemaVersion': 1,
          });

      final report = await CatalogPathMigration(firestore).migrateOwner(owner);

      expect(report.copied, 2);
      expect(report.deleted, 2);
      expect(report.skipped, 0);

      final catalog = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('catalog')
          .get();
      expect(catalog.docs.map((d) => d.id).toSet(), {'milk', 'bread'});
      expect(
        (await firestore
                .collection('owners')
                .doc(owner.value)
                .collection('catalogue')
                .get())
            .docs,
        isEmpty,
      );
    },
  );

  test(
    'skips ids that already exist under catalog and still deletes legacy',
    () async {
      final firestore = FakeFirebaseFirestore();
      await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('catalogue')
          .doc('milk')
          .set({
            'id': 'milk',
            'ownerId': owner.value,
            'name': 'Legacy milk',
            'schemaVersion': 1,
          });
      await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('catalog')
          .doc('milk')
          .set({
            'id': 'milk',
            'ownerId': owner.value,
            'name': 'Canonical milk',
            'schemaVersion': 1,
          });

      final report = await CatalogPathMigration(firestore).migrateOwner(owner);

      expect(report.copied, 0);
      expect(report.skipped, 1);
      expect(report.deleted, 1);
      final kept = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('catalog')
          .doc('milk')
          .get();
      expect(kept.data()?['name'], 'Canonical milk');
    },
  );

  test('rewrites catalogueId fields on inventory and shopping docs', () async {
    final firestore = FakeFirebaseFirestore();
    await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('inventory')
        .doc('e1')
        .set({
          'id': 'e1',
          'ownerId': owner.value,
          'name': 'Milk',
          'quantity': 1,
          'catalogueId': 'milk',
          'schemaVersion': 1,
        });
    await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('shopping')
        .doc('s1')
        .set({
          'id': 's1',
          'ownerId': owner.value,
          'listId': 'list-1',
          'name': 'Bread',
          'checked': false,
          'quantity': 1,
          'catalogueId': 'bread',
          'schemaVersion': 1,
        });

    final report = await CatalogPathMigration(firestore).migrateOwner(owner);

    expect(report.fieldRewrites, 2);
    final inventory = await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('inventory')
        .doc('e1')
        .get();
    expect(inventory.data()?['catalogId'], 'milk');
    expect(inventory.data()?.containsKey('catalogueId'), isFalse);
    final shopping = await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('shopping')
        .doc('s1')
        .get();
    expect(shopping.data()?['catalogId'], 'bread');
    expect(shopping.data()?.containsKey('catalogueId'), isFalse);
  });

  test('a second run is a no-op', () async {
    final firestore = FakeFirebaseFirestore();
    await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('catalogue')
        .doc('milk')
        .set({
          'id': 'milk',
          'ownerId': owner.value,
          'name': 'Milk',
          'schemaVersion': 1,
        });

    final first = await CatalogPathMigration(firestore).migrateOwner(owner);
    final second = await CatalogPathMigration(firestore).migrateOwner(owner);

    expect(first.copied, 1);
    expect(second.copied, 0);
    expect(second.deleted, 0);
    expect(second.fieldRewrites, 0);
  });
}
