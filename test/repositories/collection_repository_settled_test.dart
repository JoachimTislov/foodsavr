import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/repositories/collection_repository.dart';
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

// ignore: subtype_of_sealed_class
class _MockSnapshot extends Mock
    implements DocumentSnapshot<Map<String, dynamic>> {}

class _MockMetadata extends Mock implements SnapshotMetadata {}

void main() {
  late _MockDocumentReference document;
  late CollectionRepository repository;

  setUp(() {
    final firestore = _MockFirestore();
    final collections = _MockCollectionReference();
    document = _MockDocumentReference();
    when(() => firestore.collection('collections')).thenReturn(collections);
    when(() => collections.doc('shop-1')).thenReturn(document);
    repository = CollectionRepository(
      firestore,
      SyncStatus(Logger(level: Level.off)),
    );
  });

  _MockSnapshot snapshot({
    required bool exists,
    required bool hasPendingWrites,
    required bool isFromCache,
    Map<String, dynamic>? data,
  }) {
    final result = _MockSnapshot();
    final metadata = _MockMetadata();
    when(() => result.exists).thenReturn(exists);
    when(() => result.data()).thenReturn(data);
    when(() => result.metadata).thenReturn(metadata);
    when(() => metadata.hasPendingWrites).thenReturn(hasPendingWrites);
    when(() => metadata.isFromCache).thenReturn(isFromCache);
    return result;
  }

  test('a server snapshot with no pending writes is settled', () async {
    when(document.get).thenAnswer(
      (_) async => snapshot(
        exists: true,
        hasPendingWrites: false,
        isFromCache: false,
        data: {
          'id': 'shop-1',
          'name': 'Weekly',
          'productIds': ['milk'],
          'userId': 'user-1',
          'type': 'shoppingList',
        },
      ),
    );

    final (:collection, :settled) = await repository.getSettled('shop-1');

    expect(settled, isTrue);
    expect(collection?.productIds, ['milk']);
  });

  test('pending writes leave membership unsettled', () async {
    when(document.get).thenAnswer(
      (_) async => snapshot(
        exists: true,
        hasPendingWrites: true,
        isFromCache: false,
        data: {
          'id': 'shop-1',
          'name': 'Weekly',
          'productIds': <String>[],
          'userId': 'user-1',
        },
      ),
    );

    final (:collection, :settled) = await repository.getSettled('shop-1');

    expect(settled, isFalse);
    expect(collection?.productIds, isEmpty);
  });

  test('a cache snapshot is unsettled even without pending writes', () async {
    when(document.get).thenAnswer(
      (_) async => snapshot(
        exists: true,
        hasPendingWrites: false,
        isFromCache: true,
        data: {
          'id': 'shop-1',
          'name': 'Weekly',
          'productIds': ['milk'],
          'userId': 'user-1',
        },
      ),
    );

    final result = await repository.getSettled('shop-1');

    expect(result.settled, isFalse);
  });
}
