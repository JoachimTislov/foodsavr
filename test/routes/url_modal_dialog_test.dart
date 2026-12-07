import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/widgets/common/url_modal_dialog.dart';
import 'package:go_router/go_router.dart';

void main() {
  testWidgets('close during a shell transition avoids the unmounted branch', (
    tester,
  ) async {
    final branchKey = GlobalKey<NavigatorState>();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('Landing')),
        ),
        GoRoute(
          path: '/legal/terms',
          pageBuilder: (_, state) => ModalDialogPage<void>(
            key: state.pageKey,
            child: const UrlModalDialog(
              title: 'Terms of Service',
              icon: Icons.description,
              child: Text('Terms'),
            ),
          ),
        ),
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => shell,
          branches: [
            StatefulShellBranch(
              navigatorKey: branchKey,
              routes: [
                GoRoute(
                  path: '/dashboard',
                  builder: (_, _) => const Scaffold(body: Text('Dashboard')),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    var closed = false;
    unawaited(
      router.push<void>('/legal/terms').then<void>((_) => closed = true),
    );
    await tester.pumpAndSettle();
    final close = find.byKey(const Key('url_modal_close_icon'));

    // The router has accepted the new route, but the previous frame's dialog
    // still handles input until the dashboard navigator is built.
    router.go('/dashboard');
    await tester.idle();
    expect(router.routerDelegate.currentConfiguration.uri.path, '/dashboard');
    expect(branchKey.currentState, isNull);

    await tester.tap(close);
    await tester.idle();
    expect(closed, isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.byType(UrlModalDialog), findsNothing);
  });
}
