import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/widgets/common/inline_submit_field.dart';

void main() {
  late TextEditingController controller;
  late int submitted;

  setUp(() {
    controller = TextEditingController();
    submitted = 0;
  });
  tearDown(() => controller.dispose());

  Future<void> pump(WidgetTester tester, {bool Function(String)? canSubmit}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InlineSubmitField(
              controller: controller,
              tooltip: 'Add',
              canSubmit: canSubmit,
              onSubmit: () => submitted++,
            ),
          ),
        ),
      );

  VoidCallback? button(WidgetTester tester) =>
      tester.widget<IconButton>(find.byType(IconButton)).onPressed;

  testWidgets('submit is disabled while the input is empty or blank', (
    tester,
  ) async {
    await pump(tester);
    expect(button(tester), isNull);

    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    expect(button(tester), isNull);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(submitted, 0);

    await tester.enterText(find.byType(TextField), 'milk');
    await tester.pump();
    await tester.tap(find.byTooltip('Add'));
    expect(submitted, 1);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(submitted, 2);

    controller.clear();
    await tester.pump();
    expect(button(tester), isNull);
  });

  testWidgets('canSubmit narrows what counts as input', (tester) async {
    await pump(tester, canSubmit: (text) => text.length > 1);
    await tester.enterText(find.byType(TextField), 'a');
    await tester.pump();
    expect(button(tester), isNull);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(submitted, 0);

    await tester.enterText(find.byType(TextField), 'ab');
    await tester.pump();
    expect(button(tester), isNotNull);
  });

  testWidgets('without a button the keyboard still submits', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InlineSubmitField(
            controller: controller,
            tooltip: 'Add',
            showButton: false,
            onSubmit: () => submitted++,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'milk');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(find.byType(IconButton), findsNothing);
    expect(submitted, 1);
  });
}
