/// The platform's owner export runner (D7 / B1, ADR 0013).
///
/// Every registered [ExportContributor] contributes its domain's section;
/// the runner owns the order and the merge. Contributors resolve lazily, so
/// constructing the runner never opens Firestore.
library;

import 'package:clock/clock.dart';

import '../../contracts/ids.dart';
import '../../contracts/portability.dart';

/// One owner's data, merged from every domain's export section.
final class OwnerExportBundle {
  const OwnerExportBundle({
    required this.ownerId,
    required this.exportedAt,
    required this.sections,
  });

  /// The owner whose data this bundle holds.
  final OwnerId ownerId;

  /// When the export was taken.
  final DateTime exportedAt;

  /// Each domain's data, keyed by domain in sorted order.
  final Map<String, Map<String, dynamic>> sections;

  /// A JSON-ready form of the bundle.
  Map<String, dynamic> toJson() => {
    'ownerId': ownerId.value,
    'exportedAt': exportedAt.toUtc().toIso8601String(),
    'sections': sections,
  };

  @override
  String toString() => 'OwnerExportBundle(${sections.keys.join(', ')})';
}

/// Builds an [OwnerExportBundle] from every registered [ExportContributor].
class DataExportRunner {
  DataExportRunner({
    required Iterable<ExportContributor> Function() contributors,
    Clock clock = const Clock(),
  }) : _contributors = contributors,
       _clock = clock;

  final Iterable<ExportContributor> Function() _contributors;
  final Clock _clock;

  /// Exports all data of [ownerId]: every contributor's section, merged
  /// into one map keyed by domain, in deterministic sorted domain order.
  ///
  /// Throws a [StateError] when two contributors name the same domain, so
  /// an overlapping registration fails loudly instead of silently dropping
  /// one domain's data.
  Future<OwnerExportBundle> exportOwner(OwnerId ownerId) async {
    final byDomain = <String, Map<String, dynamic>>{};
    for (final contributor in _contributors()) {
      final section = await contributor.export(ownerId);
      if (byDomain.containsKey(section.domain)) {
        throw StateError(
          'Two export contributors claim the domain '
          "'${section.domain}'.",
        );
      }
      byDomain[section.domain] = section.data;
    }
    final sections = {
      for (final domain in byDomain.keys.toList()..sort())
        domain: byDomain[domain]!,
    };
    return OwnerExportBundle(
      ownerId: ownerId,
      exportedAt: _clock.now(),
      sections: sections,
    );
  }
}
