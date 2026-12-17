/// CLI: run a job by id against local SQL (#863).
///
/// Products (Norway groceries → shared_catalog_facts):
///   dart run bin/run_job.dart --job=products --db=.data/jobs.db
///   dart run bin/run_job.dart --job=products --live --limit=50 --db=.data/jobs.db
///
/// Discounts (seeded from product rows, period-gated, on behalf of user):
///   dart run bin/run_job.dart --job=discounts --owner=demo-user --db=.data/jobs.db
///   dart run bin/run_job.dart --job=discounts --owner=demo-user --period=weekly --force
///   dart run bin/run_job.dart --job=discounts --owner=demo-user --live --seed-gtin=7038010009457
library;

import 'dart:io';

import 'package:jobs/jobs.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  final packageRoot = _flag(args, 'package-root') ?? _resolvePackageRoot();
  final registry = JobConfigRegistry.loadPackageDefaults(
    packageRoot: packageRoot,
  );

  if (args.contains('--list')) {
    for (final config in registry.configs.values) {
      stdout.writeln(
        '${config.id.value}\tdomain=${config.domain}\tkind=${config.kind}'
        '\tscope=${config.scope.market}/${config.scope.categories.join('+')}'
        '\trunAs=${config.schedule.runAs}\tperiod=${config.schedule.period.name}',
      );
    }
    return;
  }

  final jobRaw = _flag(args, 'job') ?? JobIds.products.value;
  final dbPath = _flag(args, 'db') ?? p.join('.data', 'jobs.db');
  final queryGtin = _flag(args, 'query-gtin');
  final jobId = JobId.parse(jobRaw);
  final live = args.contains('--live');
  final force = args.contains('--force');
  final limit = int.tryParse(_flag(args, 'limit') ?? '');
  final owner = _flag(args, 'owner');
  final periodRaw = _flag(args, 'period');
  final seedGtinRaw = _flag(args, 'seed-gtin');
  final sourcesRaw = _flag(args, 'sources');

  final options = JobRunOptions(
    live: live,
    limit: limit,
    ownerId: owner,
    period: periodRaw == null ? null : JobPeriod.parse(periodRaw),
    seedGtins: seedGtinRaw == null ? null : [Gtin(seedGtinRaw)],
    sourceIds: sourcesRaw?.split(',').map((s) => s.trim()).toList(),
    force: force,
  );

  final store = SqliteJobsStore.open(dbPath);
  try {
    final runner = JobsRunner(
      store: store,
      registry: registry,
      packageRoot: packageRoot,
    );
    final trigger = SystemJobTrigger(runner);
    final context = JobTriggerContext(
      kind: JobTriggerKind.system,
      actorId: owner,
    );
    final result = await trigger.run(jobId, context: context, options: options);

    stdout.writeln(
      'job=${result.jobId.value} domain=${result.domain} '
      'status=${result.status} written=${result.rowsWritten} '
      'rejected=${result.rowsRejected}',
    );
    if (result.message != null) stdout.writeln(result.message);
    for (final reason in result.rejectionReasons) {
      stderr.writeln('rejected: $reason');
    }

    if (queryGtin != null) {
      final record = store.getSharedCatalogByGtin(Gtin(queryGtin));
      if (record == null) {
        stdout.writeln('query-gtin=$queryGtin → (not found)');
      } else {
        stdout.writeln(
          'query-gtin=${record.gtin.value} name=${record.name} '
          'source=${record.provenance.sourceId} '
          'confidence=${record.provenance.confidence}',
        );
      }
    }

    stdout.writeln(
      'tables: shared_catalog_facts=${store.sharedCatalogCount()} '
      'discount_facts=${store.discountFactsCount(ownerId: owner)}',
    );

    if (!result.isSuccess && result.status != 'disabled') {
      exitCode = 1;
    }
  } finally {
    store.close();
  }
}

String? _flag(List<String> args, String name) {
  final prefix = '--$name=';
  for (final arg in args) {
    if (arg.startsWith(prefix)) return arg.substring(prefix.length);
  }
  return null;
}

String _resolvePackageRoot() {
  final script = Platform.script.toFilePath();
  final fromScript = p.normalize(p.join(p.dirname(script), '..'));
  if (File(p.join(fromScript, 'pubspec.yaml')).existsSync()) {
    return fromScript;
  }
  return Directory.current.path;
}
