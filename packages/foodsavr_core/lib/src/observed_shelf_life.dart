/// Shelf life a household has seen for one product: how many days passed
/// between registering a unit and the date printed on it.
///
/// Used to estimate the expiry of a unit scanned without a readable date:
/// the scan time plus what this product usually lasted.
abstract final class ObservedShelfLife {
  /// Observations kept per product; older ones are dropped first.
  static const maxSamples = 10;

  /// Adds calendar days in the time zone of [registeredAt].
  static DateTime expiryDate(DateTime registeredAt, int days) {
    final date = DateTime.utc(
      registeredAt.year,
      registeredAt.month,
      registeredAt.day + days,
    );
    return registeredAt.isUtc
        ? date
        : DateTime(date.year, date.month, date.day);
  }

  /// Whole days from [registeredAt] to [expiresAt], or null when the date
  /// had already passed (a unit registered after its expiry says nothing
  /// about the product's shelf life).
  static int? sample({
    required DateTime registeredAt,
    required DateTime expiresAt,
  }) {
    final from = DateTime.utc(
      registeredAt.year,
      registeredAt.month,
      registeredAt.day,
    );
    final to = DateTime.utc(expiresAt.year, expiresAt.month, expiresAt.day);
    final days = to.difference(from).inDays;
    return days < 0 ? null : days;
  }

  /// [samples] with [days] appended, keeping the latest [maxSamples].
  static List<int> record(List<int> samples, int days) {
    final next = [...samples, days];
    return next.length <= maxSamples
        ? next
        : next.sublist(next.length - maxSamples);
  }

  /// The median of [samples] in whole days (rounded down), or null
  /// without samples.
  static int? median(Iterable<int> samples) {
    final sorted = samples.where((d) => d >= 0).toList()..sort();
    if (sorted.isEmpty) return null;
    return (sorted[(sorted.length - 1) ~/ 2] + sorted[sorted.length ~/ 2]) ~/ 2;
  }
}
