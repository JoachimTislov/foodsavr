import 'catalog_jobs_service_web.dart'
    if (dart.library.io) 'catalog_jobs_service_io.dart';

/// One stored catalog fact with its mandatory provenance (#863): a fact is
/// always tied to its source, confidence and license, whether it came from
/// the local SQL store (native) or the in-memory preview (web).
class CatalogJobsFact {
  const CatalogJobsFact({
    required this.gtin,
    this.name,
    required this.sourceId,
    required this.confidence,
    this.license,
  });

  final String gtin;
  final String? name;
  final String sourceId;
  final double confidence;
  final String? license;
}

/// The result of one job run as shown in the jobs screen.
class CatalogJobsRunResult {
  const CatalogJobsRunResult({
    required this.jobId,
    required this.status,
    required this.rowsWritten,
    required this.rowsRejected,
    required this.facts,
    required this.backend,
    this.message,
  });

  final String jobId;
  final String status;
  final int rowsWritten;
  final int rowsRejected;
  final List<CatalogJobsFact> facts;

  /// What actually stored the rows: the SQLite path or the web preview note.
  final String backend;
  final String? message;
}

/// The seam between the app and the `jobs` enrichment module (#863). The
/// screen behind feature module `sharedCatalog` asks only this interface;
/// the platform file picks the SQLite-backed implementation (native) or the
/// in-memory web preview.
abstract interface class CatalogJobsService {
  factory CatalogJobsService() => createCatalogJobsService();

  /// Runs the `products` job and returns the facts now stored for it.
  Future<CatalogJobsRunResult> runProducts({int? limit, bool live = false});
}
