import 'dart:io';

import 'package:jobs/jobs.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'catalog_jobs_service.dart';

/// The native implementation: the real `jobs` module, writing to its local
/// SQLite store under the app's support directory.
CatalogJobsService createCatalogJobsService() => _SqliteCatalogJobsService();

class _SqliteCatalogJobsService implements CatalogJobsService {
  @override
  Future<CatalogJobsRunResult> runProducts({
    int? limit,
    bool live = false,
  }) async {
    final packageRoot = await _packageRoot();
    final store = SqliteJobsStore.open(
      p.join((await getApplicationSupportDirectory()).path, 'jobs', 'jobs.db'),
    );
    try {
      final registry = JobConfigRegistry.loadPackageDefaults(
        packageRoot: packageRoot,
      );
      final runner = JobsRunner(
        store: store,
        registry: registry,
        packageRoot: packageRoot,
      );
      final trigger = SystemJobTrigger(runner);
      final result = await trigger.run(
        JobId.parse(JobIds.products.value),
        context: const JobTriggerContext(kind: JobTriggerKind.system),
        options: JobRunOptions(live: live, limit: limit),
      );
      final facts = [
        for (final record in store.listSharedCatalog(limit: 50))
          CatalogJobsFact(
            gtin: record.gtin.value,
            name: record.name,
            sourceId: record.provenance.sourceId,
            confidence: record.provenance.confidence,
            license: record.provenance.license,
          ),
      ];
      return CatalogJobsRunResult(
        jobId: result.jobId.value,
        status: result.status,
        rowsWritten: result.rowsWritten,
        rowsRejected: result.rowsRejected,
        facts: facts,
        backend: 'SQLite (${p.join('jobs', 'jobs.db')})',
        message: result.message,
      );
    } finally {
      store.close();
    }
  }

  /// The jobs package resolves its YAML configs and fixture paths relative to
  /// its package root. A path dependency sits next to the app in the source
  /// tree; the published/cloud layout will ship the configs as assets instead.
  Future<String> _packageRoot() async {
    for (final dir in [
      Directory(p.join(Directory.current.path, 'packages', 'jobs')),
      Directory(p.join(Directory.current.parent.path, 'packages', 'jobs')),
    ]) {
      if (await dir.exists()) return dir.path;
    }
    throw StateError('packages/jobs package root not found for job configs');
  }
}
