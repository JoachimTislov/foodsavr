import 'package:foodsavr/models/waste_insight.dart';
import 'package:foodsavr/services/insights/insight_generator.dart';

class FakeWasteInsightGenerator implements InsightGenerator<WasteInsight> {
  final WasteInsight insight;

  FakeWasteInsightGenerator([this.insight = const WasteInsight()]);

  @override
  Future<WasteInsight> generate(String userId) async => insight;
}
