import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/collection_model.dart';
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

class _MockTransaction extends Mock implements Transaction {}

class _MockWriteBatch extends Mock implements WriteBatch {}

/// Membership writes and the read-repair guard (#511).
void main() {
  late _MockFirestore firestore;
  late _MockDocumentReference collection;
  late _MockDocumentReference product;
  late _MockTransaction transaction;
  late CollectionRepository repository;

  setUpAll(() {
    registerFallbackValue(_MockDocumentReference());
    registerFallbackValue(<String, Object?>{});
    registerFallbackValue(Duration.zero);
    Future<void> handler(Transaction _) async {}
    registerFallbackValue(handler);
  });

  _MockSnapshot snapshot(Map<String, dynamic>? data) {
    final result = _MockSnapshot();
    when(() => result.data()).thenReturn(data);
    when(() => result.exists).thenReturn(data != null);
    return result;
  }

  setUp(() {
    firestore = _MockFirestore();
    collection = _MockDocumentReference();
    product = _MockDocumentReference();
    transaction = _MockTransaction();
    final collections = _MockCollectionReference();
    final products = _MockCollectionReference();
    when(() => firestore.collection('collections')).thenReturn(collections);
    when(() => firestore.collection('products')).thenReturn(products);
    when(() => collections.doc(any())).thenReturn(collection);
    when(() => products.doc(any())).thenReturn(product);
    when(() => collection.update(any())).thenAnswer((_) async {});
    when(
      () =>
          firestore.runTransaction<void>(any(), timeout: any(named: 'timeout')),
    ).thenAnswer(
      (invocation) =>
          (invocation.positionalArguments.single as TransactionHandler<void>)(
            transaction,
          ),
    );
    when(() => transaction.update(any(), any())).thenAnswer((_) => transaction);
    // Owner rules deny reading a missing product.
    when(() => transaction.get<Map<String, dynamic>>(product)).thenAnswer(
      (_) async =>
          throw FirebaseException(plugin: 'p', code: 'permission-denied'),
    );
    repository = CollectionRepository(
      firestore,
      SyncStatus(Logger(level: Level.off)),
    );
  });

  Map<Object, Object?> pruneWrite() =>
      verify(() => transaction.update(collection, captureAny())).captured.single
          as Map<Object, Object?>;

  test('a collection stored without a revision reads as revision 0', () {
    final legacy = Collection.fromJson({
      'id': 'c1',
      'name': 'Fridge',
      'productIds': ['p1'],
      'userId': 'u1',
    });

    expect(legacy.membershipRevision, 0);
  });

  test('a prune requires the revision it read and writes the next', () async {
    when(() => transaction.get<Map<String, dynamic>>(collection)).thenAnswer(
      (_) async => snapshot({
        'productIds': ['p1'],
        'membershipRevision': 4,
      }),
    );

    await repository.pruneMissingProducts('c1', ['p1']);

    final write = pruneWrite();
    expect(write['membershipRevision'], 5);
    expect(write['productIds'], isA<FieldValue>());
  });

  test('a prune of a legacy collection writes revision 1', () async {
    when(() => transaction.get<Map<String, dynamic>>(collection)).thenAnswer(
      (_) async => snapshot({
        'productIds': ['p1'],
      }),
    );

    await repository.pruneMissingProducts('c1', ['p1']);

    expect(pruneWrite()['membershipRevision'], 1);
  });

  test('the commit hook runs after the prune reads', () async {
    final calls = <String>[];
    when(() => transaction.get<Map<String, dynamic>>(collection)).thenAnswer((
      _,
    ) async {
      calls.add('read');
      return snapshot({
        'productIds': ['p1'],
      });
    });
    repository.beforePruneCommit = () async => calls.add('hook');

    await repository.pruneMissingProducts('c1', ['p1']);

    expect(calls, ['read', 'hook']);
  });

  test('every queued membership write increments the revision', () async {
    final batch = _MockWriteBatch();
    when(() => firestore.batch()).thenReturn(batch);
    when(batch.commit).thenAnswer((_) async {});

    await repository.removeProducts('c1', ['p1']);
    await repository.moveProduct('c1', 'c2', 'p1');

    final writes = [
      ...verify(() => collection.update(captureAny())).captured,
      ...verify(
        () => batch.update<Map<String, dynamic>>(collection, captureAny()),
      ).captured,
    ].cast<Map<Object, Object?>>();
    expect(writes, hasLength(3));
    for (final write in writes) {
      expect(write['membershipRevision'], isA<FieldValue>());
    }
  });

  test('a metadata edit never writes the client revision', () async {
    await repository.update(
      const Collection(
        id: 'c1',
        name: 'Renamed',
        productIds: ['p1'],
        userId: 'u1',
        membershipRevision: 2,
      ),
      metadataOnly: true,
    );

    final write =
        verify(() => collection.update(captureAny())).captured.single
            as Map<Object, Object?>;
    expect(write.keys, isNot(contains('membershipRevision')));
  });
}
