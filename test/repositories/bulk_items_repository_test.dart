import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/repositories/bulk_items_repository.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _MockFirestore extends Mock implements FirebaseFirestore {}

// ignore: subtype_of_sealed_class
class _MockCollectionReference extends Mock
    implements CollectionReference<Map<String, dynamic>> {}

class _MockSnapshot extends Mock
    implements QuerySnapshot<Map<String, dynamic>> {}

// ignore: subtype_of_sealed_class
class _MockQueryDocument extends Mock
    implements QueryDocumentSnapshot<Map<String, dynamic>> {}

// ignore: subtype_of_sealed_class
class _FakeDocument extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _FakeDocument(this.id);

  @override
  final String id;
}

/// Records the ids it deletes and updates.
class _Batch extends Fake implements WriteBatch {
  _Batch(this.onCommit);

  final Future<void> Function(_Batch) onCommit;
  final deleted = <String>{};
  final updated = <String, Object>{};

  @override
  void delete(DocumentReference document) => deleted.add(document.id);

  @override
  void update<T>(DocumentReference<T> document, T data) =>
      updated[document.id] = data as Object;

  @override
  Future<void> commit() => onCommit(this);
}

_MockSnapshot _snapshot(Map<String, Map<String, dynamic>> documents) {
  final docs = <_MockQueryDocument>[];
  for (final MapEntry(:key, :value) in documents.entries) {
    final doc = _MockQueryDocument();
    when(() => doc.id).thenReturn(key);
    when(doc.data).thenReturn(value);
    docs.add(doc);
  }
  final snapshot = _MockSnapshot();
  when(() => snapshot.docs).thenReturn(docs);
  return snapshot;
}

void main() {
  late Map<String, Map<String, dynamic>> products;
  late Map<String, Map<String, dynamic>> collections;
  late List<_Batch> batches;
  late Future<void> Function(_Batch) onCommit;
  late BulkItemsRepository repository;

  setUpAll(() => registerFallbackValue(const GetOptions()));

  setUp(() {
    products = {};
    collections = {};
    batches = [];
    onCommit = (_) async {};
    final firestore = _MockFirestore();
    for (final (name, documents) in [
      ('products', () => products),
      ('collections', () => collections),
    ]) {
      final reference = _MockCollectionReference();
      when(() => firestore.collection(name)).thenReturn(reference);
      when(
        () => reference.where('userId', isEqualTo: 'user'),
      ).thenReturn(reference);
      when(
        () => reference.get(any()),
      ).thenAnswer((_) async => _snapshot(documents()));
      when(reference.get).thenAnswer((_) async => _snapshot(documents()));
      when(() => reference.doc(any())).thenAnswer(
        (call) => _FakeDocument(call.positionalArguments.single as String),
      );
    }
    when(firestore.batch).thenAnswer((_) {
      final batch = _Batch((batch) => onCommit(batch));
      batches.add(batch);
      return batch;
    });
    repository = BulkItemsRepository(
      firestore,
      SyncStatus(Logger(level: Level.off)),
    );
  });

  void seed(int count, List<String> collectionIds) {
    final ids = [for (var i = 0; i < count; i++) 'p$i'];
    products = {for (final id in ids) id: {}};
    collections = {
      for (final id in collectionIds) id: {'productIds': ids},
    };
  }

  test(
    'a product is deleted in the batch that removes its membership',
    () async {
      seed(600, ['fridge']);

      await repository.delete('user', products.keys.toSet());

      expect(batches, hasLength(2));
      for (final batch in batches) {
        expect(batch.updated.keys, ['fridge']);
        expect(
          batch.deleted.length + batch.updated.length,
          lessThanOrEqualTo(BulkItemsRepository.maxBatchSize),
        );
      }
      expect(batches.expand((b) => b.deleted).toSet(), hasLength(600));
    },
  );

  test('retries without a collection deleted before the commit', () async {
    seed(2, ['fridge', 'gone']);
    onCommit = (batch) async {
      if (!batch.updated.containsKey('gone')) return;
      collections.remove('gone');
      throw FirebaseException(plugin: 'firestore', code: 'not-found');
    };

    await repository.delete('user', {'p0', 'p1'});

    expect(batches.last.updated.keys, ['fridge']);
    expect(batches.last.deleted, {'p0', 'p1'});
  });

  test('a rejection with every collection present is rethrown', () async {
    seed(1, ['fridge']);
    onCommit = (_) async =>
        throw FirebaseException(plugin: 'firestore', code: 'permission-denied');

    await expectLater(
      repository.delete('user', {'p0'}),
      throwsA(isA<FirebaseException>()),
    );
    expect(batches, hasLength(1));
  });

  test(
    'a move to a collection deleted before the commit fails whole',
    () async {
      seed(2, ['fridge', 'pantry']);
      collections['pantry'] = {'productIds': <String>[]};
      onCommit = (batch) async {
        if (!batch.updated.containsKey('pantry')) return;
        collections.remove('pantry');
        throw FirebaseException(plugin: 'firestore', code: 'not-found');
      };

      await expectLater(
        repository.move('user', {'p0'}, toId: 'pantry', fromId: 'fridge'),
        throwsA(isA<FirebaseException>()),
      );
      expect(batches, hasLength(1));
    },
  );

  test('counts only what is deleted', () async {
    seed(1, ['fridge']);
    products['shared'] = {'isGlobal': true};

    final deletion = await repository.delete('user', {'p0', 'shared', 'gone'});

    expect(deletion.count, 1);
  });
}
