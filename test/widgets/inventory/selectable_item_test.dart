import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/widgets/inventory/selectable_item.dart';

void main() {
  testWidgets('only the selection is exposed and focusable', (tester) async {
    final handle = tester.ensureSemantics();
    final inner = FocusNode();
    addTearDown(inner.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectableItem(
            label: 'Milk',
            selected: false,
            onToggle: () {},
            child: Checkbox(focusNode: inner, value: true, onChanged: (_) {}),
          ),
        ),
      ),
    );
    inner.requestFocus();
    await tester.pump();

    expect(inner.hasFocus, isFalse);
    expect(
      tester.getSemantics(find.byType(SelectableItem)),
      isSemantics(label: 'Milk', isChecked: false),
    );
    handle.dispose();
  });
}
