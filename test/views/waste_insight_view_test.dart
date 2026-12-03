import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/waste_insight.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/insights/insight_generator.dart';
import 'package:foodsavr/views/waste_insight_view.dart';
import 'package:foodsavr/widgets/insights/weekly_waste_bars.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/fake_waste_insight_generator.dart';
import '../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}

void main() {
  setUpAll(setUpLocalizedApp);
  setUp(() async {
    await getIt.reset();
    final auth = _Auth();
    when(auth.getUserId).thenReturn('user');
    getIt.registerSingleton<IAuthService>(auth);
  });
  tearDown(() => getIt.reset());

  testWidgets('shows the summary and weekly bars', (tester) async {
    getIt.registerSingleton<InsightGenerator<WasteInsight>>(
      FakeWasteInsightGenerator(
        WasteInsight(
          current: const UsageTotals(used: 1),
          weeks: [
            (start: DateTime(2026, 11, 26), totals: const UsageTotals(used: 1)),
          ],
        ),
      ),
    );

    await pumpLocalized(tester, const WasteInsightView());

    expect(find.byType(WeeklyWasteBars), findsOneWidget);
    expect(find.text('Used: 1'), findsOneWidget);
  });

  testWidgets('without data explains how it is collected', (tester) async {
    getIt.registerSingleton<InsightGenerator<WasteInsight>>(
      FakeWasteInsightGenerator(),
    );

    await pumpLocalized(tester, const WasteInsightView());

    expect(find.text('Nothing recorded yet'), findsOneWidget);
    expect(find.byType(WeeklyWasteBars), findsNothing);
  });
}
