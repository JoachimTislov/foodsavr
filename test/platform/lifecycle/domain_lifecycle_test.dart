import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_lifecycle.dart';
import 'package:foodsavr/platform/lifecycle/app_tasks.dart';
import 'package:foodsavr/platform/lifecycle/domain_lifecycle.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:logger/logger.dart';

void main() {
  late InMemoryLocalKeyValueStore store;
  late LocalDomainLifecycle lifecycle;

  setUp(() {
    store = InMemoryLocalKeyValueStore();
    lifecycle = LocalDomainLifecycle(store);
  });

  test('a domain no mode was set for is active', () {
    expect(lifecycle.modeOf('inventory'), DomainMode.active);
    expect(lifecycle.isActive('inventory'), isTrue);
    expect(lifecycle.isPaused('inventory'), isFalse);
    expect(lifecycle.isDisabled('inventory'), isFalse);
    expect(() => lifecycle.requireActive('inventory'), returnsNormally);
  });

  test(
    'setMode changes the mode, persists it, and notifies listeners',
    () async {
      final changes = <(String, DomainMode, DomainMode)>[];
      final unsubscribe = lifecycle.addListener((domainId, previous, next) {
        changes.add((domainId, previous, next));
      });

      await lifecycle.setMode('inventory', DomainMode.paused);

      expect(lifecycle.modeOf('inventory'), DomainMode.paused);
      expect(lifecycle.isActive('inventory'), isFalse);
      expect(lifecycle.isPaused('inventory'), isTrue);
      expect(changes, [('inventory', DomainMode.active, DomainMode.paused)]);
      expect(await store.getString('domain_lifecycle:inventory'), 'paused');

      unsubscribe();
      await lifecycle.setMode('inventory', DomainMode.active);
      expect(changes, hasLength(1));
      expect(lifecycle.modeOf('inventory'), DomainMode.active);
    },
  );

  test(
    'requireActive throws DomainPausedException for paused and disabled',
    () async {
      await lifecycle.setMode('inventory', DomainMode.paused);
      expect(
        () => lifecycle.requireActive('inventory'),
        throwsA(
          isA<DomainPausedException>()
              .having((e) => e.domainId, 'domainId', 'inventory')
              .having((e) => e.mode, 'mode', DomainMode.paused),
        ),
      );

      await lifecycle.setMode('shopping_lists', DomainMode.disabled);
      expect(
        () => lifecycle.requireActive('shopping_lists'),
        throwsA(
          isA<DomainPausedException>()
              .having((e) => e.domainId, 'domainId', 'shopping_lists')
              .having((e) => e.mode, 'mode', DomainMode.disabled),
        ),
      );
    },
  );

  test('load hydrates persisted modes, skipping unrecognized values', () async {
    await lifecycle.setMode('inventory', DomainMode.paused);
    await lifecycle.setMode('history', DomainMode.disabled);

    // A hand-written value the current code does not recognize.
    await store.setString('domain_lifecycle:suggestions', 'retired');
    await store.setString('domain_lifecycle:', 'paused');

    final reloaded = LocalDomainLifecycle(store);
    await reloaded.load();

    expect(reloaded.modeOf('inventory'), DomainMode.paused);
    expect(reloaded.modeOf('history'), DomainMode.disabled);
    // Unrecognized values read as the default: active.
    expect(reloaded.modeOf('suggestions'), DomainMode.active);
    expect(reloaded.modeOf('insights'), DomainMode.active);
    expect(reloaded.modeOf(''), DomainMode.active);
  });

  test('modes are per domain and survive a reload', () async {
    await lifecycle.setMode('inventory', DomainMode.paused);
    expect(lifecycle.modeOf('history'), DomainMode.active);

    final reloaded = LocalDomainLifecycle(store);
    await reloaded.load();
    expect(reloaded.modeOf('inventory'), DomainMode.paused);
    expect(reloaded.modeOf('history'), DomainMode.active);
  });

  test('DomainLifecycleLoadTask loads at startup with high priority', () async {
    await store.setString('domain_lifecycle:inventory', 'disabled');
    final task = DomainLifecycleLoadTask(lifecycle);

    expect(task.id, 'domain_lifecycle_load');
    expect(task.priority, 10);
    expect(lifecycle.modeOf('inventory'), DomainMode.active);

    await task.run();

    expect(lifecycle.modeOf('inventory'), DomainMode.disabled);
    expect(
      StartupTaskRunner([task], Logger(level: Level.off)).ordered.single,
      same(task as StartupTask),
    );
  });
}
