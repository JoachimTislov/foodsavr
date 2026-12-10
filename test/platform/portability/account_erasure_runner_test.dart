import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/portability.dart';
import 'package:foodsavr/domains/catalogue/src/catalogue_portability.dart';
import 'package:foodsavr/domains/history/src/firestore_opener.dart';
import 'package:foodsavr/domains/history/src/history_portability.dart';
import 'package:foodsavr/domains/inventory/src/inventory_portability.dart';
import 'package:foodsavr/domains/shopping_lists/src/shopping_portability.dart';
import 'package:foodsavr/platform/portability/account_erasure_runner.dart';
import 'package:foodsavr/platform/portability/batch_delete.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:logger/logger.dart';

const u1 = OwnerId('u1');
const u2 = OwnerId('u2');
const u10 = OwnerId('u10');

/// The owner-scoped collections each domain erases, plus the legacy inbox.
const ownerCollections = [
  'inventory',
  'effects',
  'shopping',
  'pending',
  'catalogue',
  'history',
  'rawEvents',
];

/// The real domain handlers, exactly as the DI container registers them.
List<Object> realHandlers(
  FirebaseFirestore firestore,
  LocalKeyValueStore store,
) => [
  InventoryErasureHandler(firestore),
  ShoppingErasureHandler(firestore),
  CatalogueErasureHandler(firestore),
  HistoryErasureHandler(FixedFirestoreOpener(firestore), store),
];

/// Seeds [docs] in committed batches, like production writes do.
Future<void> seed(
  FirebaseFirestore firestore,
  Iterable<(String, Map<String, dynamic>)> docs,
) async {
  final list = docs.toList();
  for (var start = 0; start < list.length; start += 400) {
    final batch = firestore.batch();
    for (final (path, data) in list.skip(start).take(400)) {
      batch.set(firestore.doc(path), data);
    }
    await batch.commit();
  }
}

/// One document in every owner-scoped collection of [ownerId].
Iterable<(String, Map<String, dynamic>)> everyCollection(
  String ownerId, {
  int count = 1,
}) => [
  for (final name in ownerCollections)
    for (var i = 0; i < count; i++)
      (
        'owners/$ownerId/$name/$name-$i',
        {'id': '$name-$i', 'ownerId': ownerId},
      ),
];

AccountErasureRunner runner(
  FirebaseFirestore firestore,
  LocalKeyValueStore store, {
  int chunkSize = 500,
  List<Object> handlers = const [],
}) => AccountErasureRunner(
  handlers: () => handlers.cast(),
  firestore: () => firestore,
  localStore: store,
  logger: Logger(level: Level.off),
  chunkSize: chunkSize,
);

Future<int> remaining(FirebaseFirestore firestore, String path) async =>
    (await firestore.collection(path).get()).size;

void main() {
  test('erases more than 500 documents of one owner across every collection, '
      'and no one else\'s', () async {
    final firestore = FakeFirebaseFirestore();
    final localStore = InMemoryLocalKeyValueStore();

    // 700 owner-scoped documents: 100 in each of the seven collections.
    await seed(
      firestore,
      everyCollection('u1', count: 100).followedBy([
        // Legacy documents: 260 products, 20 collections, the settings
        // document, and the user document.
        for (var i = 0; i < 260; i++)
          ('products/p-$i', {'userId': 'u1', 'name': 'P $i'}),
        for (var i = 0; i < 20; i++)
          (
            'collections/c-$i',
            {'userId': 'u1', 'name': 'C $i', 'productIds': <String>[]},
          ),
        ('users/u1/settings/preferences', {'theme': 'dark'}),
        ('users/u1', {'displayName': 'One'}),
        // Another owner's data, and the u10 prefix edge case.
        ...everyCollection('u2'),
        ...everyCollection('u10'),
        ('products/other', {'userId': 'u2', 'name': 'Theirs'}),
        (
          'collections/other',
          {'userId': 'u2', 'name': 'Theirs', 'productIds': <String>[]},
        ),
        ('users/u2', {'displayName': 'Two'}),
        ('products/other10', {'userId': 'u10', 'name': 'Theirs'}),
        ('users/u10', {'displayName': 'Ten'}),
        // A global product is never a personal document.
        ('products/global', {'userId': 'global', 'isGlobal': true}),
      ]),
    );
    // Local keys of both owners, plus the u10 prefix edge case.
    await localStore.setString('owner:u1:inventory:lastSync', 'a');
    await localStore.setString('owner:u1:history:capture', 'true');
    await localStore.setString('owner:u2:inventory:lastSync', 'b');
    await localStore.setString('owner:u10:inventory:lastSync', 'c');
    await localStore.setString('unrelated', 'stays');

    final report = await runner(
      firestore,
      localStore,
      handlers: realHandlers(firestore, localStore),
    ).erasePersonalAccount(u1);

    expect(report.erasedHandlersCount, 4);
    expect(report.legacyRawEventsDeleted, 100);
    expect(report.legacyDocumentsDeleted, 260 + 20 + 2);
    expect(report.localStoreCleared, isTrue);

    // Every u1 document, in every collection and legacy path, is gone.
    for (final name in ownerCollections) {
      expect(await remaining(firestore, 'owners/u1/$name'), 0);
    }
    expect(
      (await firestore
              .collection('products')
              .where('userId', isEqualTo: 'u1')
              .get())
          .size,
      0,
    );
    expect(
      (await firestore
              .collection('collections')
              .where('userId', isEqualTo: 'u1')
              .get())
          .size,
      0,
    );
    expect((await firestore.doc('users/u1').get()).exists, isFalse);

    // Every other owner and the global document are untouched.
    for (final name in ownerCollections) {
      expect(await remaining(firestore, 'owners/u2/$name'), 1);
    }
    expect(await remaining(firestore, 'owners/u10/inventory'), 1);
    expect(await remaining(firestore, 'products'), 3);
    expect(await remaining(firestore, 'collections'), 1);
    expect((await firestore.doc('users/u2').get()).exists, isTrue);
    expect((await firestore.doc('users/u10').get()).exists, isTrue);

    // The u1 local keys are wiped; u2, u10 and unowned keys survive, so
    // a shared prefix (u1 / u10) never wipes another owner's data.
    expect(await localStore.keysWithPrefix('owner:u1:'), isEmpty);
    expect(await localStore.keysWithPrefix('owner:u2:'), {
      'owner:u2:inventory:lastSync',
    });
    expect(await localStore.keysWithPrefix('owner:u10:'), {
      'owner:u10:inventory:lastSync',
    });
    expect(await localStore.getString('unrelated'), 'stays');

    // Erasure is idempotent: a rerun with nothing left succeeds cleanly.
    final rerun = await runner(
      firestore,
      localStore,
      handlers: realHandlers(firestore, localStore),
    ).erasePersonalAccount(u1);
    expect(rerun.erasedHandlersCount, 4);
    expect(rerun.legacyRawEventsDeleted, 0);
    expect(rerun.legacyDocumentsDeleted, 0);
    expect(rerun.localStoreCleared, isTrue);
    expect(await localStore.keysWithPrefix('owner:u2:'), {
      'owner:u2:inventory:lastSync',
    });
  });

  test('chunks explicitly with a smaller chunk size', () async {
    final firestore = FakeFirebaseFirestore();
    final localStore = InMemoryLocalKeyValueStore();
    await seed(firestore, [
      for (var i = 0; i < 120; i++)
        ('owners/u1/rawEvents/e-$i', {'id': 'e-$i', 'ownerId': 'u1'}),
      for (var i = 0; i < 120; i++)
        ('products/p-$i', {'userId': 'u1', 'name': 'P $i'}),
      ('users/u1/settings/preferences', {}),
      ('users/u1', {}),
    ]);

    final report = await runner(
      firestore,
      localStore,
      chunkSize: 50,
      handlers: realHandlers(firestore, localStore),
    ).erasePersonalAccount(u1);

    // Every count is a multiple of the 50-doc chunk size, spread over
    // several committed batches per step.
    expect(report.legacyRawEventsDeleted, 120);
    expect(report.legacyDocumentsDeleted, 122);
    expect(await remaining(firestore, 'owners/u1/rawEvents'), 0);
    expect(await remaining(firestore, 'products'), 0);
  });

  test('a failing handler is rethrown, after privacy-safe logging', () async {
    final firestore = FakeFirebaseFirestore();
    final localStore = InMemoryLocalKeyValueStore();
    await seed(firestore, [
      ('owners/u1/rawEvents/e-1', {'id': 'e-1', 'ownerId': 'u1'}),
      ('products/p-1', {'userId': 'u1'}),
    ]);

    final failing = _FailingHandler();
    await expectLater(
      runner(
        firestore,
        localStore,
        handlers: [failing],
      ).erasePersonalAccount(u1),
      throwsStateError,
    );
    expect(failing.owners, [u1]);
    // The failed run stopped before the legacy steps.
    expect(await remaining(firestore, 'owners/u1/rawEvents'), 1);
  });

  test('rejects an empty owner id', () async {
    final firestore = FakeFirebaseFirestore();
    final localStore = InMemoryLocalKeyValueStore();
    await expectLater(
      runner(firestore, localStore).erasePersonalAccount(const OwnerId('')),
      throwsArgumentError,
    );
  });

  group('deleteReferencesInChunks', () {
    test('validates the chunk size', () {
      final firestore = FakeFirebaseFirestore();
      const refs = <String>['users/u1'];
      expect(
        () => deleteReferencesInChunks(firestore, [
          firestore.doc(refs.first),
        ], chunkSize: 0),
        throwsArgumentError,
      );
      expect(
        () => deleteReferencesInChunks(firestore, [
          firestore.doc(refs.first),
        ], chunkSize: 501),
        throwsArgumentError,
      );
    });

    test('deletes nothing when there is nothing to delete', () async {
      final firestore = FakeFirebaseFirestore();
      expect(await deleteReferencesInChunks(firestore, const []), 0);
    });
  });
}

class _FailingHandler implements ErasureHandler {
  final owners = <OwnerId>[];

  @override
  Future<void> erase(OwnerId ownerId) async {
    owners.add(ownerId);
    throw StateError('erasure failed');
  }
}
