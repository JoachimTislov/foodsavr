import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/services/app_update_monitor.dart';
import 'package:foodsavr/widgets/common/app_update_banner.dart';
import 'package:logger/logger.dart';

import '../../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);

  AppUpdateMonitor monitor(
    Future<String?> Function() fetch,
    void Function() reload,
  ) => AppUpdateMonitor(
    loadedRevision: 'old-revision',
    fetchServedRevision: fetch,
    reload: reload,
    logger: Logger(level: Level.off),
  );

  testWidgets('offers refresh on every screen when the release differs', (
    tester,
  ) async {
    var reloads = 0;
    final update = monitor(() async => 'new-revision', () => reloads++);
    addTearDown(update.dispose);
    await update.check();

    await pumpLocalized(
      tester,
      AppUpdateBanner(
        monitor: update,
        child: const Text('login screen content'),
      ),
    );

    expect(find.text('login screen content'), findsOneWidget);
    expect(
      find.text('A new version is available. Refresh to load it.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Refresh'));
    expect(reloads, 1);
  });

  testWidgets('stays hidden when the running build is current', (tester) async {
    final update = monitor(() async => 'old-revision', () {});
    addTearDown(update.dispose);
    await update.check();

    await pumpLocalized(
      tester,
      AppUpdateBanner(
        monitor: update,
        child: const Text('login screen content'),
      ),
    );

    expect(find.text('login screen content'), findsOneWidget);
    expect(find.text('Refresh'), findsNothing);
  });
}
