import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/widgets/common/retry_scaffold.dart';

import '../../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);

  testWidgets('invokes onFirstLoad once after initial load succeeds', (
    tester,
  ) async {
    final loading = Completer<void>();
    var firstLoads = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: RetryScaffold(
          onRefresh: () => loading.future,
          onFirstLoad: () => firstLoads++,
          body: const Text('Loaded'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(firstLoads, 0);

    loading.complete();
    await tester.pumpAndSettle();

    expect(firstLoads, 1);
    expect(find.text('Loaded'), findsOneWidget);
  });

  testWidgets('invokes onFirstLoad once even when initial load fails', (
    tester,
  ) async {
    var attempts = 0;
    var firstLoads = 0;

    await pumpLocalized(
      tester,
      RetryScaffold(
        onRefresh: () async {
          attempts++;
          throw StateError('offline');
        },
        onFirstLoad: () => firstLoads++,
        body: const Text('Loaded'),
      ),
    );

    expect(attempts, 1);
    expect(firstLoads, 1);

    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(firstLoads, 1);
  });
}
