import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/action_edge.dart';
import 'package:foodsavr/widgets/common/action_dock.dart';

void main() {
  const width = 400.0;

  Future<void> pump(
    WidgetTester tester,
    ActionEdge edge, {
    bool wrap = false,
  }) async {
    tester.view.physicalSize = const Size(width, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: wrap
              ? ActionDock.wrap(
                  edge: edge,
                  actions: const [Text('Sort'), Text('View')],
                )
              : ActionDock(
                  edge: edge,
                  content: const Text('Title'),
                  actions: const [Text('Sort'), Text('View')],
                ),
        ),
      ),
    );
  }

  testWidgets('trailing docks the action cluster after the content', (
    tester,
  ) async {
    await pump(tester, ActionEdge.trailing);

    final title = tester.getRect(find.text('Title'));
    final sort = tester.getRect(find.text('Sort'));
    final view = tester.getRect(find.text('View'));
    expect(sort.left, greaterThan(title.right));
    expect(view.left, greaterThan(sort.right));
    expect(view.left - sort.right, lessThan(24));
    expect(view.right, closeTo(width, 1));
  });

  testWidgets('leading docks the action cluster before the content', (
    tester,
  ) async {
    await pump(tester, ActionEdge.leading);

    final title = tester.getRect(find.text('Title'));
    final sort = tester.getRect(find.text('Sort'));
    final view = tester.getRect(find.text('View'));
    expect(sort.left, closeTo(0, 1));
    expect(view.left, greaterThan(sort.right));
    expect(view.left - sort.right, lessThan(24));
    expect(title.left, greaterThan(view.right));
  });

  testWidgets('a wrapping group stays on the chosen edge', (tester) async {
    await pump(tester, ActionEdge.trailing, wrap: true);
    final view = tester.getRect(find.text('View'));
    expect(view.right, closeTo(width, 1));

    await pump(tester, ActionEdge.leading, wrap: true);
    final sort = tester.getRect(find.text('Sort'));
    expect(sort.left, closeTo(0, 1));
  });
}
