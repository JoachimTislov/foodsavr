import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/widgets/common/adaptive_route.dart';
import 'package:foodsavr/widgets/common/adaptive_sheet.dart';
import 'package:go_router/go_router.dart';

void main() {
  Future<void> setWindow(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<bool?>? pushedResult;

  Future<void> openRoute(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => pushedResult = AdaptiveRoute.push<bool>(
                context,
                builder: (context) => SizedBox(
                  width: double.infinity,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('body'),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        child: const Text('done'),
                      ),
                    ],
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  double dialogWidth(WidgetTester tester) {
    final surface = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(Material),
    );
    return tester.getSize(surface.first).width;
  }

  testWidgets('Compact pushes a full-screen page, not a dialog', (
    tester,
  ) async {
    await setWindow(tester, const Size(390, 844));
    await openRoute(tester);

    expect(find.byType(Dialog), findsNothing);
    expect(tester.getSize(find.byType(SizedBox).first).width, 390);

    await tester.tap(find.text('done'));
    await tester.pumpAndSettle();
    expect(find.text('body'), findsNothing);
  });

  testWidgets('Medium pushes a fixed-width dialog that returns its value', (
    tester,
  ) async {
    await setWindow(tester, const Size(768, 900));
    await openRoute(tester);

    expect(find.byType(Dialog), findsOneWidget);
    expect(dialogWidth(tester), AdaptiveSheet.dialogWidth);

    await tester.tap(find.text('done'));
    await tester.pumpAndSettle();
    expect(find.text('body'), findsNothing);
    expect(await pushedResult, isTrue);
  });

  testWidgets('Expanded caps the dialog height below the window height', (
    tester,
  ) async {
    await setWindow(tester, const Size(1200, 900));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => AdaptiveRoute.push<void>(
                context,
                builder: (context) => const SizedBox(
                  width: double.infinity,
                  height: 2000,
                  child: Text('tall body'),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    final surface = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(Material),
    );
    final size = tester.getSize(surface.first);
    expect(size.width, AdaptiveSheet.dialogWidth);
    expect(size.height, 900 * 0.85);
  });

  group('AdaptivePage', () {
    Future<void> openPage(WidgetTester tester, Size size) async {
      await setWindow(tester, size);
      final router = GoRouter(
        initialLocation: '/home',
        routes: [
          GoRoute(
            path: '/home',
            builder: (context, state) => Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => context.push('/modal'),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/modal',
            pageBuilder: (context, state) => AdaptivePage<void>(
              key: state.pageKey,
              child: const Scaffold(
                key: Key('modal-page'),
                body: Text('modal body'),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('shows a fixed-width dialog on expanded windows', (
      tester,
    ) async {
      await openPage(tester, const Size(1200, 900));

      expect(find.byType(Dialog), findsOneWidget);
      expect(dialogWidth(tester), AdaptiveSheet.dialogWidth);
    });

    testWidgets('stays a full-screen page on compact windows', (tester) async {
      await openPage(tester, const Size(390, 844));

      expect(find.byType(Dialog), findsNothing);
      expect(tester.getSize(find.byKey(const Key('modal-page'))).width, 390);
    });
  });
}
