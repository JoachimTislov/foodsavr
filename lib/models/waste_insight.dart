/// Units used and thrown away in one stretch of time.
class UsageTotals {
  final int used;
  final int discarded;

  const UsageTotals({this.used = 0, this.discarded = 0});

  int get total => used + discarded;

  /// Share of [total] that was thrown away; null when nothing was recorded.
  double? get wasteRatio => total == 0 ? null : discarded / total;
}

/// The totals of the seven days beginning at [start].
typedef WeekUsage = ({DateTime start, UsageTotals totals});

/// Thrown-away units of one category; a null [category] is uncategorized.
typedef CategoryWaste = ({String? category, int quantity});

/// What was used and thrown away recently.
class WasteInsight {
  /// Length of the current and of the previous period.
  static const int periodDays = 30;

  final UsageTotals current;
  final UsageTotals previous;

  /// Most discarded categories of the current period, largest first.
  final List<CategoryWaste> topDiscarded;

  /// Consecutive weeks, oldest first; the last one ends now.
  final List<WeekUsage> weeks;

  const WasteInsight({
    this.current = const UsageTotals(),
    this.previous = const UsageTotals(),
    this.topDiscarded = const [],
    this.weeks = const [],
  });

  /// Whether neither period has any recorded action.
  bool get isEmpty => current.total == 0 && previous.total == 0;

  /// Change of the waste ratio in percentage points since the previous period;
  /// null unless both periods have actions.
  int? get trendPoints {
    final now = current.wasteRatio;
    final before = previous.wasteRatio;
    if (now == null || before == null) return null;
    return (now * 100).round() - (before * 100).round();
  }
}
