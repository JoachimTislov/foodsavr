import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/inventory/src/firestore_inventory_api.dart';
import 'package:foodsavr/domains/inventory/src/inventory_portability.dart';

const owner = OwnerId('owner-1');
const other = OwnerId('owner-2');

Future<void> seed(FakeFirebaseFirestore firestore) async {
  final inventory = firestore
      .collection('owners')
      .doc(owner.value)
      .collection('inventory');
  await inventory.doc('e1').set({
    'id': 'e1',
    'ownerId': owner.value,
    'name': 'Milk',
    'quantity': 2,
    'schemaVersion': 1,
    'catalogId': 'milk',
    'createdAt': Timestamp.fromDate(DateTime.utc(2026, 12, 9, 10, 30)),
    'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 12, 10, 12, 0)),
  });
  await firestore
      .collection('owners')
      .doc(owner.value)
      .collection('effects')
      .doc('op-1')
      .set({
        'id': 'op-1',
        'ownerId': owner.value,
        'operationId': 'op-1',
        'kind': 'add',
        'appliedAt': Timestamp.fromDate(DateTime.utc(2026, 12, 9)),
        'quantity': 2,
        'lines': [
          {'entryId': 'e1', 'productId': 'milk', 'quantity': 2},
        ],
      });
  // Another owner's data stays out of the export.
  await firestore
      .collection('owners')
      .doc(other.value)
      .collection('inventory')
      .doc('e9')
      .set({
        'id': 'e9',
        'ownerId': other.value,
        'name': 'Theirs',
        'quantity': 1,
      });
}

void main() {
  test(
    'exports the inventory and effects of the owner only as JSON-safe data',
    () async {
      final firestore = FakeFirebaseFirestore();
      await seed(firestore);

      final section = await InventoryExportContributor(firestore).export(owner);

      expect(section.domain, 'inventory');
      final encoded = jsonEncode(section.data);
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      final inventory = decoded['inventory'] as List;
      final effects = decoded['effects'] as List;
      expect(inventory, hasLength(1));
      expect((inventory.single as Map)['id'], 'e1');
      expect(
        (inventory.single as Map)['createdAt'],
        '2026-12-09T10:30:00.000Z',
      );
      expect(effects, hasLength(1));
      expect((effects.single as Map)['operationId'], 'op-1');
      expect((effects.single as Map)['appliedAt'], '2026-12-09T00:00:00.000Z');
    },
  );

  test('erases every document of the owner, chunked past 500', () async {
    final firestore = FakeFirebaseFirestore();
    final inventory = firestore
        .collection('owners')
        .doc(owner.value)
        .collection('inventory');
    // 600 entry documents: more than one 500-op batch.
    for (var i = 0; i < 600; i++) {
      await inventory.doc('e$i').set({
        'id': 'e$i',
        'ownerId': owner.value,
        'name': 'Milk $i',
        'quantity': 1,
        'schemaVersion': 1,
      });
    }
    await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('effects')
        .doc('op-1')
        .set({
          'id': 'op-1',
          'ownerId': owner.value,
          'operationId': 'op-1',
          'kind': 'add',
          'appliedAt': '2026-12-09T00:00:00.000Z',
          'quantity': 1,
          'lines': const [],
        });

    await InventoryErasureHandler(firestore).erase(owner);

    expect((await inventory.get()).docs, isEmpty);
    expect(
      (await firestore
              .collection('owners')
              .doc(owner.value)
              .collection('effects')
              .get())
          .docs,
      isEmpty,
    );
  });

  test('erasure is safe to repeat and leaves other owners alone', () async {
    final firestore = FakeFirebaseFirestore();
    await seed(firestore);

    final handler = InventoryErasureHandler(firestore);
    await handler.erase(owner);
    await handler.erase(owner);

    expect(
      (await firestore
              .collection('owners')
              .doc(owner.value)
              .collection('inventory')
              .get())
          .docs,
      isEmpty,
    );
    expect(
      (await firestore
              .collection('owners')
              .doc(other.value)
              .collection('inventory')
              .get())
          .docs,
      hasLength(1),
    );
  });

  test('the api still resolves an erased owner', () async {
    final firestore = FakeFirebaseFirestore();
    await seed(firestore);
    await InventoryErasureHandler(firestore).erase(owner);

    final entries = await FirestoreInventoryApi(firestore).listEntries(owner);
    expect(entries, isEmpty);
  });
}
