import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The suite every [LocalKeyValueStore] implementation must pass.
void runStoreSuite(String name, LocalKeyValueStore Function() build) {
  group(name, () {
    late LocalKeyValueStore store;

    setUp(() {
      store = build();
    });

    test(
      'writes and reads strings, bools and ints, and removes them',
      () async {
        await store.setString('a', 'value');
        await store.setBool('flag', true);
        await store.setInt('count', 7);

        expect(await store.getString('a'), 'value');
        expect(await store.getBool('flag'), true);
        expect(await store.getInt('count'), 7);
        expect(await store.getString('missing'), isNull);
        expect(await store.getBool('missing'), isNull);
        expect(await store.getInt('missing'), isNull);

        await store.remove('a');
        expect(await store.getString('a'), isNull);
      },
    );

    test('a scope prefixes every key with "prefix:"', () async {
      final scoped = store.scope('suggestions');
      await scoped.setString('key', 'cached');

      expect(await scoped.getString('key'), 'cached');
      expect(await store.getString('suggestions:key'), 'cached');
      expect(await store.getString('key'), isNull);

      await scoped.remove('key');
      expect(await scoped.getString('key'), isNull);
    });

    test('a rejected prefix never reaches the store', () {
      expect(() => store.scope(''), throwsArgumentError);
      expect(() => store.scope('has space'), throwsArgumentError);
      expect(() => store.scope('owner:u1: inventory'), throwsArgumentError);
    });

    test('the scopes "a" and "ab" stay isolated', () async {
      final a = store.scope('a');
      final ab = store.scope('ab');
      await a.setString('key', 'from-a');
      await ab.setString('key', 'from-ab');

      expect(await a.getString('key'), 'from-a');
      expect(await ab.getString('key'), 'from-ab');

      await a.clear();
      expect(await a.getString('key'), isNull);
      expect(
        await ab.getString('key'),
        'from-ab',
        reason: 'clearing "a:" must not touch "ab:"',
      );
    });

    test(
      'keysWithPrefix lists and clearPrefix erases exactly the prefix',
      () async {
        await store.setString('a:x', '1');
        await store.setString('a:y', '2');
        await store.setString('ab:x', '3');
        await store.setString('b:x', '4');

        expect(await store.keysWithPrefix('a'), {
          'a:x',
          'a:y',
          'ab:x',
        }, reason: 'a plain prefix matches every key that starts with it');
        expect(await store.keysWithPrefix('a:'), {'a:x', 'a:y'});
        expect(await store.keysWithPrefix('ab:'), {'ab:x'});

        await store.clearPrefix('a:');
        expect(await store.keysWithPrefix('a:'), isEmpty);
        expect(await store.getString('ab:x'), '3');
        expect(await store.getString('b:x'), '4');
      },
    );

    test('an owner scope namespaces per owner and domain', () async {
      final u1 = store.scopeForOwner('inventory', const OwnerId('u1'));
      final u10 = store.scopeForOwner('inventory', const OwnerId('u10'));
      await u1.setString('entry-1', 'u1 stock');
      await u10.setString('entry-1', 'u10 stock');

      expect(await u1.getString('entry-1'), 'u1 stock');
      expect(await u10.getString('entry-1'), 'u10 stock');
      expect(await store.getString('owner:u1:inventory:entry-1'), 'u1 stock');
      expect(await store.getString('owner:u10:inventory:entry-1'), 'u10 stock');
    });

    test(
      'clearOwner erases every domain of one owner and no one else',
      () async {
        final u1Inventory = store.scopeForOwner(
          'inventory',
          const OwnerId('u1'),
        );
        final u1History = store.scopeForOwner('history', const OwnerId('u1'));
        final u10Inventory = store.scopeForOwner(
          'inventory',
          const OwnerId('u10'),
        );
        final u1ColonInventory = store.scopeForOwner(
          'inventory',
          const OwnerId('u1:x'),
        );
        final unowned = store.scope('suggestions');
        await u1Inventory.setString('entry-1', 'stock');
        await u1History.setString('event-1', 'fact');
        await u10Inventory.setString('entry-1', 'stock');
        await u1ColonInventory.setString('entry-1', 'colon-stock');
        await unowned.setString('cache', 'derived');

        await store.clearOwner(const OwnerId('u1'));

        expect(await u1Inventory.getString('entry-1'), isNull);
        expect(await u1History.getString('event-1'), isNull);
        expect(
          await u10Inventory.getString('entry-1'),
          'stock',
          reason: 'Owner u10 must survive erasing owner u1',
        );
        expect(
          await u1ColonInventory.getString('entry-1'),
          'colon-stock',
          reason: 'Owner u1:x must survive erasing owner u1',
        );
        expect(await unowned.getString('cache'), 'derived');
        expect(
          await store.keysWithPrefix('owner:u1:'),
          isEmpty,
          reason: 'no domain of the owner survives',
        );
      },
    );

    test('clearAll wipes everything', () async {
      await store.setString('a', '1');
      await store.setString('owner:u1:inventory:b', '2');

      await store.clearAll();

      expect(await store.keysWithPrefix(''), isEmpty);
    });
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  runStoreSuite('InMemoryLocalKeyValueStore', InMemoryLocalKeyValueStore.new);

  runStoreSuite('SharedPreferencesLocalKeyValueStore', () {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    return SharedPreferencesLocalKeyValueStore(SharedPreferencesAsync());
  });
}
