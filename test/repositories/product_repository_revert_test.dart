import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/repositories/product_repository.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _MockFirestore extends Mock implements FirebaseFirestore {}

// ignore: subtype_of_sealed_class
class _MockCollectionReference extends Mock
    implements CollectionReference<Map<String, dynamic>> {}

// ignore: subtype_of_sealed_class
class _MockDocumentReference extends Mock
    implements DocumentReference<Map<String, dynamic>> {}

class _MockSnapshot extends Mock
    implements QuerySnapshot<Map<String, dynamic>> {}

class _MockWriteBatch extends Mock implements WriteBatch {}

void main() {
  test('reverting an import reads only the listed products', () async {
    registerFallbackValue(_MockDocumentReference());
    registerFallbackValue(<String, dynamic>{});
    final firestore = _MockFirestore();
    final snapshot = _MockSnapshot();
    when(() => snapshot.docs).thenReturn([]);
    final products = _MockCollectionReference();
    final collections = _MockCollectionReference();
    final owners = _MockCollectionReference();
    final owner = _MockDocumentReference();
    when(() => firestore.collection('products')).thenReturn(products);
    when(() => firestore.collection('collections')).thenReturn(collections);
    when(() => firestore.collection('owners')).thenReturn(owners);
    when(() => owners.doc('user')).thenReturn(owner);
    when(() => owner.collection('rawEvents')).thenReturn(owners);
    when(
      () => owners.doc(any(that: startsWith('userCommand'))),
    ).thenReturn(_MockDocumentReference());
    for (final reference in [products, collections]) {
      when(
        () => reference.where('userId', isEqualTo: 'user'),
      ).thenReturn(reference);
      when(reference.get).thenAnswer((_) async => snapshot);
    }
    final queried = <List<Object?>>[];
    when(
      () =>
          products.where(FieldPath.documentId, whereIn: any(named: 'whereIn')),
    ).thenAnswer((call) {
      queried.add(
        (call.namedArguments[#whereIn] as Iterable<Object?>).toList(),
      );
      return products;
    });
    final batch = _MockWriteBatch();
    when(firestore.batch).thenReturn(batch);
    when(batch.commit).thenAnswer((_) async {});
    final ids = [for (var i = 0; i < 31; i++) 'p$i'];

    await ProductRepository(
      firestore,
      SyncStatus(Logger(level: Level.off)),
    ).revertImport('user', 'receipt:rema:abc', ids);

    expect(queried, [ids.sublist(0, 30), ids.sublist(30)]);
  });
}
