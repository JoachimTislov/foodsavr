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

  testWidgets('applies the top inset once when the banner is shown', (
    tester,
  ) async {
    final update = monitor(() async => 'new-revision', () {});
    addTearDown(update.dispose);
    await update.check();

    var childTopPadding = -1.0;
    await pumpLocalized(
      tester,
      MediaQuery(
        data: const MediaQueryData(
          size: Size(800, 600),
          padding: EdgeInsets.only(top: 24),
        ),
        child: AppUpdateBanner(
          monitor: update,
          child: Builder(
            builder: (context) {
              childTopPadding = MediaQuery.paddingOf(context).top;
              return const Text('login screen content');
            },
          ),
        ),
      ),
    );

    final bannerRow = find.ancestor(
      of: find.text('A new version is available. Refresh to load it.'),
      matching: find.byType(Row),
    );
    // The banner's SafeArea accounts for the status-bar inset (24) plus its
    // own 6px vertical padding...
    expect(tester.getTopLeft(bannerRow).dy, 30);
    // ...and the content below it must not apply the same inset again.
    expect(childTopPadding, 0);
    expect(find.text('login screen content'), findsOneWidget);
  });
}
