import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/collection_model.dart';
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

/// Records the ids it deletes and sets, and every update in order.
class _Batch extends Fake implements WriteBatch {
  _Batch(this.onCommit);

  final Future<void> Function(_Batch) onCommit;
  final deleted = <String>{};
  final written = <String>{};
  final updates = <(String, Map<String, Object?>)>[];

  Map<String, Map<String, Object?>> get updated => {
    for (final (id, data) in updates) id: data,
  };

  @override
  void delete(DocumentReference document) => deleted.add(document.id);

  @override
  void set<T>(DocumentReference<T> document, T data, [SetOptions? options]) =>
      written.add(document.id);

  @override
  void update<T>(DocumentReference<T> document, T data) =>
      updates.add((document.id, Map<String, Object?>.from(data as Map)));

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

  group('membershipRevision', () {
    final increment = FieldValue.increment(1);

    /// Every collection update in [batches], checking that no collection is
    /// updated twice in one batch.
    List<Map<String, Map<String, Object?>>> updatesPerBatch() => [
      for (final batch in batches)
        () {
          final ids = [for (final (id, _) in batch.updates) id];
          expect(ids.toSet(), hasLength(ids.length), reason: '$ids');
          return batch.updated;
        }(),
    ];

    test('a move and its undo increment each collection once', () async {
      seed(2, ['fridge', 'freezer']);
      collections['pantry'] = {'productIds': <String>[]};

      final undo = await repository.move('user', {'p0', 'p1'}, toId: 'pantry');
      await undo();

      final [moved, undone] = updatesPerBatch();
      final added = FieldValue.arrayUnion(['p0', 'p1']);
      final removed = FieldValue.arrayRemove(['p0', 'p1']);
      expect(moved, {
        'pantry': {'productIds': added, Collection.revisionField: increment},
        'fridge': {'productIds': removed, Collection.revisionField: increment},
        'freezer': {'productIds': removed, Collection.revisionField: increment},
      });
      expect(undone, {
        'pantry': {'productIds': removed, Collection.revisionField: increment},
        'fridge': {'productIds': added, Collection.revisionField: increment},
        'freezer': {'productIds': added, Collection.revisionField: increment},
      });
    });

    test('a move into a collection already holding the products still '
        'increments it, and its undo leaves it alone', () async {
      seed(1, ['fridge', 'pantry']);

      final undo = await repository.move(
        'user',
        {'p0'},
        toId: 'pantry',
        fromId: 'fridge',
      );
      await undo();

      final [moved, undone] = updatesPerBatch();
      expect(moved['pantry'], {
        'productIds': FieldValue.arrayUnion(['p0']),
        Collection.revisionField: increment,
      });
      expect(undone.keys, ['fridge']);
    });

    test(
      'a delete merges a list\'s membership and text item updates',
      () async {
        seed(1, ['shop']);
        collections['shop']!['textItems'] = {
          't1': {'name': 'Milk'},
        };

        final deletion = await repository.delete(
          'user',
          {'p0'},
          listId: 'shop',
          textItemIds: {'t1'},
        );
        await deletion.undo();

        final [deleted, undone] = updatesPerBatch();
        expect(deleted, {
          'shop': {
            'productIds': FieldValue.arrayRemove(['p0']),
            Collection.revisionField: increment,
            'textItems.t1': FieldValue.delete(),
          },
        });
        expect(undone, {
          'shop': {
            'productIds': FieldValue.arrayUnion(['p0']),
            Collection.revisionField: increment,
            'textItems.t1': {'name': 'Milk'},
          },
        });
        expect(batches.last.written, {'p0'});
      },
    );

    test('a text item change alone leaves the revision unchanged', () async {
      collections = {
        'shop': {
          'productIds': <String>[],
          'textItems': {
            't1': {'name': 'Milk'},
          },
        },
      };

      final deletion = await repository.delete(
        'user',
        {},
        listId: 'shop',
        textItemIds: {'t1'},
      );
      await deletion.undo();

      for (final batch in updatesPerBatch()) {
        expect(batch['shop']!.keys, ['textItems.t1']);
      }
    });

    test(
      'a chunked delete increments each collection once per batch',
      () async {
        seed(600, ['fridge', 'freezer']);

        final deletion = await repository.delete('user', products.keys.toSet());
        await deletion.undo();

        final perBatch = updatesPerBatch();
        expect(perBatch, hasLength(4));
        for (final batch in perBatch) {
          expect(batch.keys, unorderedEquals(['fridge', 'freezer']));
          for (final update in batch.values) {
            expect(update[Collection.revisionField], increment);
          }
        }
      },
    );
  });
}
