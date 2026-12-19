import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/services/app_update_monitor.dart';
import 'package:logger/logger.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppUpdateMonitor monitor({
    String loaded = 'old-revision',
    required Future<String?> Function() fetch,
    required void Function() reload,
  }) => AppUpdateMonitor(
    loadedRevision: loaded,
    fetchServedRevision: fetch,
    reload: reload,
    logger: Logger(level: Level.off),
  );

  test(
    'detects a newer deployed revision once and reloads on refresh',
    () async {
      var fetches = 0;
      var reloads = 0;
      final update = monitor(
        fetch: () async {
          fetches++;
          return 'new-revision';
        },
        reload: () => reloads++,
      );
      addTearDown(update.dispose);

      expect(update.updateAvailable, isFalse);
      await update.check();
      expect(update.updateAvailable, isTrue);
      await update.check();
      expect(fetches, 1);

      update.refresh();
      expect(reloads, 1);
    },
  );

  test('ignores the same revision and failed checks', () async {
    for (final fetch in <Future<String?> Function()>[
      () async => 'old-revision',
      () async => '',
      () async => null,
      () async => throw StateError('offline'),
    ]) {
      final update = monitor(fetch: fetch, reload: () {});
      addTearDown(update.dispose);
      await update.check();
      expect(update.updateAvailable, isFalse);
    }
  });

  test('does not check builds without an embedded revision', () async {
    var fetches = 0;
    final update = monitor(
      loaded: '',
      fetch: () async {
        fetches++;
        return 'new-revision';
      },
      reload: () {},
    );
    addTearDown(update.dispose);

    await update.check();
    expect(fetches, 0);
    expect(update.isSupported, isFalse);
  });

  test('start checks immediately and stops after an update', () async {
    final served = Completer<String?>();
    var fetches = 0;
    final update = monitor(
      fetch: () {
        fetches++;
        return served.future;
      },
      reload: () {},
    );
    addTearDown(update.dispose);

    update.start();
    expect(fetches, 1);
    served.complete('new-revision');
    await pumpEventQueue();
    expect(update.updateAvailable, isTrue);
  });
}
