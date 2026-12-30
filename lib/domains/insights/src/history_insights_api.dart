/// The [InsightsApi] adapter that reads history and the current inventory
/// (ADR 0013, #766).
library;

import 'package:domain/insights.dart' as domain;
import 'package:injectable/injectable.dart';

import '../api.dart';

/// Computes the activity feed and the waste, spend, and expiring snapshots.
@LazySingleton(as: InsightsApi)
class HistoryInsightsApi extends domain.HistoryInsightsApi {
  HistoryInsightsApi(super.history, super.inventory, {super.clock});
}
