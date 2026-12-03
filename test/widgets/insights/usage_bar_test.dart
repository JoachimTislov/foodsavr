import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/widgets/insights/usage_bar.dart';

void main() {
  for (final direction in TextDirection.values) {
    testWidgets('the bar grows from the start edge in ${direction.name}', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: direction,
            child: const Scaffold(
              // Stretched, as in WeeklyWasteBars.
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  UsageBar(
                    label: 'Used',
                    value: 1,
                    largest: 4,
                    color: Colors.red,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      final row = tester.getRect(find.byType(UsageBar));
      final bar = tester.getRect(find.byType(DecoratedBox).last);
      expect(bar.width, row.width / 4);
      if (direction == TextDirection.ltr) {
        expect(bar.left, row.left);
      } else {
        expect(bar.right, row.right);
      }
    });
  }
}
