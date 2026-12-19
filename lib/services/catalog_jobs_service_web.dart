import 'catalog_jobs_service.dart';

/// The web implementation: browsers have no Dart FFI, so the real SQLite
/// store cannot run there. This is an in-memory preview of the jobs screen,
/// clearly labeled in the UI; the real SQL path stays the native app and the
/// `run_job` CLI (#863). No fact here is presented as live data.
CatalogJobsService createCatalogJobsService() => _WebCatalogJobsService();

class _WebCatalogJobsService implements CatalogJobsService {
  static const _previewFacts = [
    CatalogJobsFact(
      gtin: '7038010009457',
      name: 'Preview dairy drink',
      sourceId: 'fixture',
      confidence: 1.0,
      license: 'internal-fixture',
    ),
    CatalogJobsFact(
      gtin: '3017620422003',
      name: 'Preview spread',
      sourceId: 'openfoodfacts',
      confidence: 0.81,
      license: 'ODbL',
    ),
    CatalogJobsFact(
      gtin: '5449000000996',
      name: 'Preview soft drink',
      sourceId: 'openprices_dump',
      confidence: 0.8,
      license: 'ODbL',
    ),
  ];

  @override
  Future<CatalogJobsRunResult> runProducts({
    int? limit,
    bool live = false,
  }) async {
    final facts = limit == null
        ? _previewFacts
        : _previewFacts.take(limit).toList();
    return CatalogJobsRunResult(
      jobId: 'products',
      status: 'ok',
      rowsWritten: facts.length,
      rowsRejected: 0,
      facts: facts,
      backend: 'web preview (in-memory; SQLite runs on native and CLI)',
      message: 'Web preview: facts are placeholders, not live enrichment.',
    );
  }
}
