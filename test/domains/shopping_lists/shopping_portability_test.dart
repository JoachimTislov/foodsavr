import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/shopping_lists/src/shopping_portability.dart';

const owner = OwnerId('owner-1');
const other = OwnerId('owner-2');

void main() {
  test(
    'exports the shopping and pending collections of the owner only as JSON-safe data',
    () async {
      final firestore = FakeFirebaseFirestore();
      final shopping = firestore
          .collection('owners')
          .doc(owner.value)
          .collection('shopping');
      await shopping.doc('e1').set({
        'id': 'e1',
        'ownerId': owner.value,
        'listId': 'list-1',
        'name': 'Milk',
        'checked': false,
        'quantity': 1,
        'schemaVersion': 1,
        'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 12, 9, 8, 15)),
      });
      await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('pending')
          .doc('op-1')
          .set({
            'operationId': 'op-1',
            'ownerId': owner.value,
            'listEntryId': 'e1',
            'kind': 'add',
            'lines': const [],
            'createdAt': Timestamp.fromDate(DateTime.utc(2026, 12, 9)),
            'schemaVersion': 1,
          });
      await firestore
          .collection('owners')
          .doc(other.value)
          .collection('shopping')
          .doc('e9')
          .set({
            'id': 'e9',
            'ownerId': other.value,
            'listId': 'list-1',
            'name': 'Theirs',
            'checked': false,
            'quantity': 1,
            'schemaVersion': 1,
          });

      final section = await ShoppingExportContributor(firestore).export(owner);

      expect(section.domain, 'shopping_lists');
      final encoded = jsonEncode(section.data);
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      expect(decoded['shopping'] as List, hasLength(1));
      expect(decoded['pending'] as List, hasLength(1));
      expect(((decoded['shopping'] as List).single as Map)['id'], 'e1');
      expect(
        ((decoded['shopping'] as List).single as Map)['updatedAt'],
        '2026-12-09T08:15:00.000Z',
      );
      expect(
        ((decoded['pending'] as List).single as Map)['createdAt'],
        '2026-12-09T00:00:00.000Z',
      );
    },
  );

  test('erases shopping and pending, chunked past 500 documents', () async {
    final firestore = FakeFirebaseFirestore();
    final shopping = firestore
        .collection('owners')
        .doc(owner.value)
        .collection('shopping');
    // 600 entries: more than one 500-op batch, plus 300 paused operations.
    for (var i = 0; i < 600; i++) {
      await shopping.doc('e$i').set({
        'id': 'e$i',
        'ownerId': owner.value,
        'listId': 'list-1',
        'name': 'Milk $i',
        'checked': false,
        'quantity': 1,
        'schemaVersion': 1,
      });
    }
    final pending = firestore
        .collection('owners')
        .doc(owner.value)
        .collection('pending');
    for (var i = 0; i < 300; i++) {
      await pending.doc('op$i').set({
        'operationId': 'op$i',
        'ownerId': owner.value,
        'listEntryId': 'e$i',
        'kind': 'add',
        'lines': const [],
        'createdAt': '2026-12-09T00:00:00.000Z',
        'schemaVersion': 1,
      });
    }
    await firestore
        .collection('owners')
        .doc(other.value)
        .collection('shopping')
        .doc('e9')
        .set({
          'id': 'e9',
          'ownerId': other.value,
          'listId': 'list-1',
          'name': 'Theirs',
          'checked': false,
          'quantity': 1,
          'schemaVersion': 1,
        });

    final handler = ShoppingErasureHandler(firestore);
    await handler.erase(owner);
    await handler.erase(owner);

    expect((await shopping.get()).docs, isEmpty);
    expect((await pending.get()).docs, isEmpty);
    expect(
      (await firestore
              .collection('owners')
              .doc(other.value)
              .collection('shopping')
              .get())
          .docs,
      hasLength(1),
    );
  });
}
