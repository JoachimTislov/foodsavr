import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/app/domain_migration_coordinator.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/shopping_lists/testing.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// An inventory whose migration the test scripts.
class _ScriptedInventory extends FakeInventoryApi {
  int calls = 0;
  Completer<void>? gate;
  Object? error;
  int written = 42;

  @override
  Future<int> migrateLegacyOwner(OwnerId ownerId) async {
    calls++;
    if (gate != null) await gate!.future;
    if (error != null) throw error!;
    return written;
  }
}

/// A shopping-lists API whose migration the test scripts.
class _ScriptedShopping extends FakeShoppingListsApi {
  int calls = 0;
  Object? error;

  @override
  Future<int> migrateLegacyOwner(OwnerId ownerId) async {
    calls++;
    if (error != null) throw error!;
    return 7;
  }
}

/// Captures what the logger printed, to prove privacy-safe logging.
class _MemoryOutput extends LogOutput {
  final List<String> lines = [];

  @override
  void output(OutputEvent event) {
    lines.add(event.lines.join('\n'));
  }
}

void main() {
  const owner = OwnerId('owner-1');
  const otherOwner = OwnerId('owner-2');

  late _ScriptedInventory inventory;
  late _ScriptedShopping shopping;
  late _MemoryOutput logs;
  late DomainMigrationCoordinator coordinator;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    inventory = _ScriptedInventory();
    shopping = _ScriptedShopping();
    logs = _MemoryOutput();
    coordinator = DomainMigrationCoordinator(
      keyValueStore: SharedPreferencesLocalKeyValueStore(
        SharedPreferencesAsync(),
      ),
      logger: Logger(output: logs, level: Level.all),
      inventoryResolver: () => inventory,
      shoppingResolver: () => shopping,
    );
  });

  test('runs both migrations once and skips forever after', () async {
    await coordinator.migrateFor(owner);
    expect(inventory.calls, 1);
    expect(shopping.calls, 1);

    // The marker makes every later sign-in an O(1) no-op.
    await coordinator.migrateFor(owner);
    await coordinator.migrateFor(owner);
    expect(inventory.calls, 1);
    expect(shopping.calls, 1);
  });

  test('skips an owner whose marker is already set', () async {
    await SharedPreferencesLocalKeyValueStore(SharedPreferencesAsync())
        .scopeForOwner('app', owner)
        .setBool(DomainMigrationCoordinator.markerKey, true);

    await coordinator.migrateFor(owner);

    expect(inventory.calls, 0);
    expect(shopping.calls, 0);
  });

  test('migrates each owner independently', () async {
    await coordinator.migrateFor(owner);
    await coordinator.migrateFor(otherOwner);

    expect(inventory.calls, 2);
    expect(shopping.calls, 2);
  });

  test('deduplicates concurrent calls for one owner', () async {
    inventory.gate = Completer<void>();
    final first = coordinator.migrateFor(owner);
    final second = coordinator.migrateFor(owner);
    inventory.gate!.complete();

    await Future.wait([first, second]);

    expect(inventory.calls, 1);
    expect(shopping.calls, 1);
  });

  test('retries after a failure and logs the runtime type only', () async {
    inventory.error = StateError('the owner list is unavailable');

    await coordinator.migrateFor(owner);
    expect(inventory.calls, 1);
    // A failed run leaves no marker: the next sign-in tries again.
    inventory.error = null;
    await coordinator.migrateFor(owner);
    expect(inventory.calls, 2);

    // The log names the failure's kind, never its content or the owner.
    final logged = logs.lines.join('\n');
    expect(logged, contains('StateError'));
    expect(logged, isNot(contains('the owner list is unavailable')));
    expect(logged, isNot(contains(owner.value)));

    // Once both migrations complete, the marker sticks again: the run
    // after the failure was the last one.
    await coordinator.migrateFor(owner);
    expect(inventory.calls, 2);
  });

  test('a shopping failure alone also leaves the marker unset', () async {
    shopping.error = TimeoutException('offline');

    await coordinator.migrateFor(owner);
    shopping.error = null;
    await coordinator.migrateFor(owner);

    expect(inventory.calls, 2);
    expect(shopping.calls, 2);

    final logged = logs.lines.join('\n');
    expect(logged, contains('TimeoutException'));
    expect(logged, isNot(contains('offline')));
  });

  test('an unresolvable domain skips without failing the other', () async {
    final solo = DomainMigrationCoordinator(
      keyValueStore: SharedPreferencesLocalKeyValueStore(
        SharedPreferencesAsync(),
      ),
      logger: Logger(level: Level.off),
      inventoryResolver: () => throw StateError('not registered'),
      shoppingResolver: () => shopping,
    );

    await solo.migrateFor(owner);

    expect(shopping.calls, 1);

    // The completed shopping migration alone still marks the owner: the
    // inventory was never part of this graph.
    await solo.migrateFor(owner);
    expect(shopping.calls, 1);
  });
}
