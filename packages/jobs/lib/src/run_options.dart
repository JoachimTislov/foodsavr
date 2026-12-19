/// Runtime options for a job invocation (CLI / system trigger).
library;

import 'job_id.dart';
import 'models.dart';

/// How often a period-gated job (e.g. discounts) may run for an owner.
enum JobPeriod {
  daily,
  weekly,
  biweekly,
  monthly;

  static JobPeriod parse(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'daily':
        return JobPeriod.daily;
      case 'weekly':
        return JobPeriod.weekly;
      case 'biweekly':
      case 'fortnightly':
        return JobPeriod.biweekly;
      case 'monthly':
        return JobPeriod.monthly;
      default:
        throw FormatException('unknown job period', raw);
    }
  }

  Duration get duration => switch (this) {
    JobPeriod.daily => const Duration(days: 1),
    JobPeriod.weekly => const Duration(days: 7),
    JobPeriod.biweekly => const Duration(days: 14),
    JobPeriod.monthly => const Duration(days: 30),
  };
}

/// Options passed when running a [JobId].
final class JobRunOptions {
  const JobRunOptions({
    this.live = false,
    this.limit,
    this.sourceIds,
    this.ownerId,
    this.period,
    this.seedGtins,
    this.force = false,
  });

  /// When true, network sources (OFF, Open Prices; optional SerpAPI) may run.
  final bool live;

  /// Cap rows fetched/processed for this run (local safety).
  final int? limit;

  /// Restrict to these source ids; null = all enabled sources for the mode.
  final List<String>? sourceIds;

  /// User the system runs on behalf of (discounts). Null = system-wide.
  final String? ownerId;

  /// Period gate for discounts; null uses config default.
  final JobPeriod? period;

  /// Optional GTIN subset; otherwise seed from all shared_catalog_facts.
  final List<Gtin>? seedGtins;

  /// Ignore period gate and re-run immediately.
  final bool force;
}
