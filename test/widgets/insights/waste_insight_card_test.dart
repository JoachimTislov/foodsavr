import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/waste_insight.dart';
import 'package:foodsavr/widgets/insights/waste_insight_card.dart';
import 'package:foodsavr/widgets/insights/weekly_waste_bars.dart';

import '../../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);

  const populated = WasteInsight(
    current: UsageTotals(used: 6, discarded: 2),
    previous: UsageTotals(used: 1, discarded: 1),
    topDiscarded: [
      (category: 'dairy', quantity: 1),
      (category: null, quantity: 1),
    ],
  );

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    String language = 'en',
  }) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpLocalized(
      tester,
      Scaffold(body: SingleChildScrollView(child: child)),
      language: language,
    );
  }

  testWidgets('the empty card explains the data and is inert', (tester) async {
    var taps = 0;
    await pump(
      tester,
      WasteInsightCard(insight: const WasteInsight(), onTap: () => taps++),
    );

    expect(find.text('Nothing recorded yet'), findsOneWidget);
    expect(find.textContaining('on stock you have'), findsOneWidget);
    expect(find.textContaining('on a product'), findsNothing);
    await tester.tap(find.byType(WasteInsightCard));
    expect(taps, 0);
  });

  testWidgets('the populated card shows figures and opens', (tester) async {
    var taps = 0;
    await pump(
      tester,
      WasteInsightCard(insight: populated, onTap: () => taps++),
    );

    for (final text in [
      '6',
      '2',
      '25 %',
      'Down 25 points from the previous 30 days',
      'Dairy: 1',
      'Uncategorized: 1',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    await tester.tap(find.byType(WasteInsightCard));
    expect(taps, 1);
  });

  testWidgets('card and weekly bars fit a narrow window in nb', (tester) async {
    await pump(
      tester,
      Column(
        children: [
          WasteInsightCard(insight: populated, onTap: () {}),
          WeeklyWasteBars(
            weeks: [
              (
                start: DateTime(2026, 11, 26),
                totals: const UsageTotals(used: 3, discarded: 1),
              ),
            ],
          ),
        ],
      ),
      language: 'nb',
    );

    expect(tester.takeException(), isNull);
    expect(find.textContaining('waste.'), findsNothing);
    expect(find.text('Brukt: 3'), findsOneWidget);
    expect(find.text('Kastet: 1'), findsOneWidget);
  });
}
