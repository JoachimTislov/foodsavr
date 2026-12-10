import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/portability.dart';
import 'package:foodsavr/interfaces/i_preferences_repository.dart';
import 'package:foodsavr/models/user_preferences_model.dart';
import 'package:foodsavr/platform/portability/account_erasure_runner.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/repositories/account_data_repository.dart';
import 'package:logger/logger.dart';

/// Records the deletion callback the repository passes, and runs it.
class _FakePreferences implements IPreferencesRepository {
  var deleted = false;

  @override
  Future<void> deleteForUser(
    String userId,
    Future<void> Function() deleteRemoteData,
  ) async {
    await deleteRemoteData();
    deleted = true;
  }

  @override
  UserPreferences? getCached(String userId) => throw UnimplementedError();

  @override
  Future<UserPreferences> load(String userId) => throw UnimplementedError();

  @override
  Future<void> save(String userId, UserPreferences preferences) =>
      throw UnimplementedError();
}

/// Records the owners it was asked to erase, without touching Firestore.
class _RecordingHandler implements ErasureHandler {
  final owners = <OwnerId>[];

  @override
  Future<void> erase(OwnerId ownerId) async {
    owners.add(ownerId);
  }
}

Future<void> seed(FakeFirebaseFirestore firestore) async {
  for (var i = 0; i < 600; i++) {
    await firestore.collection('products').doc('p-$i').set({
      'userId': 'user-1',
      'name': 'P $i',
    });
  }
  for (var i = 0; i < 30; i++) {
    await firestore.collection('collections').doc('c-$i').set({
      'userId': 'user-1',
      'name': 'C $i',
      'productIds': <String>[],
    });
  }
  for (var i = 0; i < 600; i++) {
    await firestore
        .collection('owners')
        .doc('user-1')
        .collection('rawEvents')
        .doc('e-$i')
        .set({'id': 'e-$i', 'ownerId': 'user-1'});
  }
  await firestore.doc('users/user-1/settings/preferences').set({
    'theme': 'dark',
  });
  await firestore.doc('users/user-1').set({'displayName': 'One'});
  // Another user's data stays put.
  await firestore.doc('products/other').set({'userId': 'user-2'});
  await firestore.doc('owners/user-2/rawEvents/e-1').set({
    'id': 'e-1',
    'ownerId': 'user-2',
  });
}

void main() {
  test('without a runner, erases the legacy documents in chunks', () async {
    final firestore = FakeFirebaseFirestore();
    await seed(firestore);
    final preferences = _FakePreferences();
    // More than 500 legacy documents never fit one batch; this must not
    // overflow it.
    final repository = AccountDataRepository(firestore, preferences);

    await repository.deleteForUser('user-1');

    expect(preferences.deleted, isTrue);
    expect(
      (await firestore
              .collection('products')
              .where('userId', isEqualTo: 'user-1')
              .get())
          .size,
      0,
    );
    expect(
      (await firestore
              .collection('collections')
              .where('userId', isEqualTo: 'user-1')
              .get())
          .size,
      0,
    );
    expect(
      (await firestore.collection('owners/user-1/rawEvents').get()).size,
      0,
    );
    expect((await firestore.doc('users/user-1').get()).exists, isFalse);
    // Another user's documents are untouched.
    expect((await firestore.doc('products/other').get()).exists, isTrue);
    expect(
      (await firestore.collection('owners/user-2/rawEvents').get()).size,
      1,
    );
  });

  test('delegates to the erasure runner when one is wired in', () async {
    final firestore = FakeFirebaseFirestore();
    await seed(firestore);
    final preferences = _FakePreferences();
    final localStore = InMemoryLocalKeyValueStore();
    await localStore.setString('owner:user-1:inventory:lastSync', 'a');
    await localStore.setString('owner:user-2:inventory:lastSync', 'b');
    final handler = _RecordingHandler();
    final runner = AccountErasureRunner(
      handlers: () => [handler],
      firestore: () => firestore,
      localStore: localStore,
      logger: Logger(level: Level.off),
    );
    final repository = AccountDataRepository(
      firestore,
      preferences,
      erasureRunner: runner,
    );

    await repository.deleteForUser('user-1');

    expect(preferences.deleted, isTrue);
    expect(handler.owners, [const OwnerId('user-1')]);
    // The runner's own steps ran too: legacy documents, raw events, and the
    // owner-scoped local data of the account, and only theirs.
    expect(
      (await firestore
              .collection('products')
              .where('userId', isEqualTo: 'user-1')
              .get())
          .size,
      0,
    );
    expect((await firestore.doc('users/user-1').get()).exists, isFalse);
    expect(
      (await firestore.collection('owners/user-1/rawEvents').get()).size,
      0,
    );
    expect(await localStore.keysWithPrefix('owner:user-1:'), isEmpty);
    expect(await localStore.keysWithPrefix('owner:user-2:'), {
      'owner:user-2:inventory:lastSync',
    });
  });
}
