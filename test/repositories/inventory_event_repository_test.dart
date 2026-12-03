// The Firestore classes are sealed but mocking them is the only seam here.
// ignore_for_file: subtype_of_sealed_class
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/inventory_command.dart';
import 'package:foodsavr/repositories/inventory_event_repository.dart';
import 'package:mocktail/mocktail.dart';

class _Firestore extends Mock implements FirebaseFirestore {}

class _Collection extends Mock
    implements CollectionReference<Map<String, dynamic>> {}

class _Document extends Mock
    implements DocumentReference<Map<String, dynamic>> {}

class _Query extends Mock implements Query<Map<String, dynamic>> {}

class _Snapshot extends Mock implements QuerySnapshot<Map<String, dynamic>> {}

class _Doc extends Mock
    implements QueryDocumentSnapshot<Map<String, dynamic>> {}

void main() {
  test('reads user commands and skips imports and malformed events', () async {
    final since = DateTime(2026, 11);
    final occurredAt = DateTime(2026, 12, 1);
    Map<String, dynamic> event(String source, Object? payload) => {
      'source': source,
      'externalId': 'x',
      'occurredAt': Timestamp.fromDate(occurredAt),
      'payload': payload,
    };
    final documents = [
      event('userCommand', {
        'type': 'discarded',
        'productId': 'p',
        'quantity': 2,
        'category': 'dairy',
      }),
      event('receipt', {'items': 3}),
      event('userCommand', {'type': 'unknown', 'productId': 'p'}),
      event('userCommand', null),
    ];
    final firestore = _Firestore();
    final owners = _Collection();
    final owner = _Document();
    final inbox = _Collection();
    final query = _Query();
    final snapshot = _Snapshot();
    when(() => firestore.collection('owners')).thenReturn(owners);
    when(() => owners.doc('user')).thenReturn(owner);
    when(() => owner.collection('rawEvents')).thenReturn(inbox);
    when(
      () => inbox.where(
        'occurredAt',
        isGreaterThanOrEqualTo: Timestamp.fromDate(since),
      ),
    ).thenReturn(query);
    when(query.get).thenAnswer((_) async => snapshot);
    final docs = [for (final data in documents) _Doc()..stub(data)];
    when(() => snapshot.docs).thenReturn(docs);

    final commands = await InventoryEventRepository(
      firestore,
    ).listSince('user', since);

    expect(commands, hasLength(1));
    expect(commands.single.type, InventoryCommandType.discarded);
    expect(commands.single.quantity, 2);
    expect(commands.single.category, 'dairy');
    expect(commands.single.occurredAt, occurredAt);
    expect(commands.single.id, 'userCommand:app:x');
  });
}

extension on _Doc {
  void stub(Map<String, dynamic> value) => when(data).thenReturn(value);
}
