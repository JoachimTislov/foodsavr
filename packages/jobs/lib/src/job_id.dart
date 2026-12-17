/// Stable id of a declared job. Domains reference jobs only through this.
///
/// Config YAML lives under `packages/jobs/config/`; ids must match.
final class JobId {
  const JobId(this.value);

  factory JobId.parse(String raw) {
    final value = raw.trim();
    if (value.isEmpty) {
      throw const FormatException('JobId must not be blank');
    }
    return JobId(value);
  }

  final String value;

  @override
  bool operator ==(Object other) => other is JobId && other.value == value;

  @override
  int get hashCode => Object.hash(runtimeType, value);

  @override
  String toString() => 'JobId($value)';
}

/// Well-known job ids shipped with this module.
///
/// Domains import these constants instead of hard-coding strings.
abstract final class JobIds {
  /// Shared-catalog GTIN product facts (fixture / OFF / …).
  static const products = JobId('products');

  /// Discount observations stub (schema only; no inventing prices).
  static const discounts = JobId('discounts');

  static const all = [products, discounts];
}
