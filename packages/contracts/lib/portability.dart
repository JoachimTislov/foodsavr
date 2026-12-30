/// What a domain provides for data export and account erasure.
///
/// The platform layer runs these for every domain. It owns the order, the
/// chunking, and the local store wipe; a domain owns only its own data.
library;

import 'ids.dart';

/// One domain's part of a data export.
final class ExportSection {
  const ExportSection({required this.domain, required this.data});

  /// The domain the data belongs to, for example `inventory`.
  final String domain;

  /// The domain's data for one owner, ready to be serialized.
  final Map<String, dynamic> data;

  @override
  String toString() => 'ExportSection($domain)';
}

/// A domain that contributes its data to an owner's export.
abstract interface class ExportContributor {
  /// Returns the data this domain holds for [ownerId].
  Future<ExportSection> export(OwnerId ownerId);
}

/// A domain that erases its data for an owner.
///
/// Erasing must be complete when it returns and safe to repeat: a rerun after
/// a failure erases what is left and reports success when nothing is left.
abstract interface class ErasureHandler {
  /// Erases every record this domain holds for [ownerId].
  Future<void> erase(OwnerId ownerId);
}
