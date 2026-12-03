import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/widgets/common/quick_actions.dart';

void main() {
  late List<String> log;

  setUp(() => log = []);

  Future<void> pump(WidgetTester tester, {bool empty = false}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            floatingActionButton: QuickActions(
              actions: [
                if (!empty)
                  QuickAction(
                    label: 'Option',
                    icon: Icons.edit,
                    onSelected: () => log.add('option'),
                  ),
              ],
              child: FloatingActionButton(
                tooltip: 'Add',
                onPressed: () => log.add('tap'),
                child: const Icon(Icons.add),
              ),
            ),
          ),
        ),
      );

  testWidgets('a tap keeps the default action', (tester) async {
    await pump(tester);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    expect(log, ['tap']);
    expect(find.text('Option'), findsNothing);
  });

  testWidgets('long-press opens the actions, past the tooltip', (tester) async {
    await pump(tester);

    await tester.longPress(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Option'));
    await tester.pumpAndSettle();

    expect(log, ['option']);
  });

  testWidgets('right-click opens the actions', (tester) async {
    await pump(tester);

    await tester.tap(
      find.byType(FloatingActionButton),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();

    expect(find.text('Option'), findsOneWidget);
    expect(log, isEmpty);
  });

  testWidgets('without actions the gestures do nothing', (tester) async {
    await pump(tester, empty: true);

    await tester.tap(
      find.byType(FloatingActionButton),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();

    expect(find.byType(PopupMenuItem<QuickAction>), findsNothing);
  });
}
