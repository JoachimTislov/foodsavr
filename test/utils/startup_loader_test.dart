import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/utils/startup_loader.dart';

void main() {
  late int dismissals;
  late StartupLoaderGate gate;

  setUp(() {
    dismissals = 0;
    gate = StartupLoaderGate.withDismiss(() => dismissals++);
  });

  Future<void> settle(WidgetTester tester, String path) async {
    await tester.pumpWidget(const SizedBox());
    gate.routeSettled(path);
    await tester.pump();
  }

  testWidgets('stays up while the router shows the splash', (tester) async {
    await settle(tester, '/splash');

    expect(dismissals, 0);
    expect(gate.isDismissed, isFalse);
  });

  for (final path in [
    '/dashboard',
    '/dashboard/my-products',
    '/dashboard/registry',
    '/dashboard/receipts',
    '/dashboard/purchases',
    '/dashboard/waste',
    '/dashboard/activity',
    '/my-inventory',
    '/shopping-lists',
    '/select-products',
  ]) {
    testWidgets('stays up on $path until its first data renders', (
      tester,
    ) async {
      await settle(tester, path);
      expect(dismissals, 0);

      gate.ready();
      await tester.pump();

      expect(dismissals, 1);
      expect(gate.isDismissed, isTrue);
    });
  }

  for (final path in ['/', '/auth', '/privacy', '/web-access', '/missing']) {
    testWidgets('is dismissed after the first frame of $path', (tester) async {
      await settle(tester, path);

      expect(dismissals, 1);
    });
  }

  testWidgets('is dismissed once, however many signals arrive', (tester) async {
    await settle(tester, '/auth');
    gate.ready();
    gate.dismissNow();
    await settle(tester, '/');

    expect(dismissals, 1);
  });

  test('a startup error dismisses it at once', () {
    gate.dismissNow();

    expect(dismissals, 1);
  });
}
