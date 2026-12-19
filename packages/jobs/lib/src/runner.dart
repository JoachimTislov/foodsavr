/// Executes a declared job by [JobId] against the SQL store.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'job_config.dart';
import 'job_id.dart';
import 'models.dart';
import 'repository.dart';
import 'run_options.dart';
import 'sources/fixture_product_source.dart';
import 'sources/open_food_facts_source.dart';
import 'sources/open_prices_dump_source.dart';
import 'sources/open_prices_source.dart';
import 'sources/serpapi_source.dart';
import 'sources/source.dart';
import 'trigger.dart';

final class JobRunResult {
  const JobRunResult({
    required this.jobId,
    required this.domain,
    required this.status,
    required this.rowsWritten,
    required this.rowsRejected,
    this.message,
    this.rejectionReasons = const [],
  });

  final JobId jobId;
  final String domain;
  final String status;
  final int rowsWritten;
  final int rowsRejected;
  final String? message;
  final List<String> rejectionReasons;

  bool get isSuccess =>
      status == 'ok' || status == 'stub' || status == 'skipped_period';
}

/// Runs jobs declared in [JobConfigRegistry]. Domains call this with a [JobId].
final class JobsRunner {
  JobsRunner({
    required this.store,
    required this.registry,
    String? packageRoot,
    Map<String, ProductSource>? productSources,
    Map<String, DiscountSource>? discountSources,
  }) : packageRoot = packageRoot ?? _guessPackageRoot(),
       productSources =
           productSources ??
           {
             'fixture': FixtureProductSource(
               packageRoot: packageRoot ?? _guessPackageRoot(),
             ),
             'openfoodfacts': OpenFoodFactsProductSource(),
             'openprices': OpenPricesProductSource(),
             'openprices_dump': OpenPricesDumpProductSource(
               packageRoot: packageRoot ?? _guessPackageRoot(),
             ),
             'serpapi': SerpApiProductSource(),
           },
       discountSources =
           discountSources ??
           {
             'openprices': OpenPricesDiscountSource(),
             'openprices_dump': OpenPricesDumpDiscountSource(
               packageRoot: packageRoot ?? _guessPackageRoot(),
             ),
             'serpapi': SerpApiDiscountSource(),
             'fixture': const _FixtureDiscountSource(),
           };

  final SqliteJobsStore store;
  final JobConfigRegistry registry;
  final String packageRoot;
  final Map<String, ProductSource> productSources;
  final Map<String, DiscountSource> discountSources;

  Future<JobRunResult> run(
    JobId jobId, {
    JobTriggerContext trigger = const JobTriggerContext(
      kind: JobTriggerKind.system,
    ),
    JobRunOptions options = const JobRunOptions(),
  }) async {
    final startedAt = DateTime.now().toUtc();
    final config = registry.require(jobId);
    if (!config.enabled) {
      final result = JobRunResult(
        jobId: jobId,
        domain: config.domain,
        status: 'disabled',
        rowsWritten: 0,
        rowsRejected: 0,
        message: 'job ${jobId.value} is disabled in config',
      );
      _record(config, trigger, startedAt, result, options);
      return result;
    }

    late final JobRunResult result;
    switch (config.kind) {
      case 'products':
        result = await _runProducts(config, options);
      case 'discounts':
        result = await _runDiscounts(config, options, trigger);
      default:
        result = JobRunResult(
          jobId: jobId,
          domain: config.domain,
          status: 'error',
          rowsWritten: 0,
          rowsRejected: 0,
          message: 'unsupported job kind: ${config.kind}',
        );
    }

    _record(config, trigger, startedAt, result, options);
    return result;
  }

  void _record(
    JobConfig config,
    JobTriggerContext trigger,
    DateTime startedAt,
    JobRunResult result,
    JobRunOptions options,
  ) {
    final period = (options.period ?? config.schedule.period).name;
    store.recordJobRun(
      jobId: config.id.value,
      domain: config.domain,
      triggerKind: trigger.kindName,
      startedAt: startedAt,
      finishedAt: DateTime.now().toUtc(),
      rowsWritten: result.rowsWritten,
      rowsRejected: result.rowsRejected,
      status: result.status,
      message: result.message,
      ownerId: options.ownerId ?? trigger.actorId,
      period: period,
    );
  }

  Future<JobRunResult> _runProducts(
    JobConfig config,
    JobRunOptions options,
  ) async {
    final sourceIds =
        options.sourceIds ??
        [
          for (final source in config.sources)
            if (source.enabledByDefault) source.id,
        ];

    var written = 0;
    var rejected = 0;
    final reasons = <String>[];
    final messages = <String>[];
    final categoryScope = config.scope.categories.first;

    for (final sourceId in sourceIds) {
      final sourceConfig = config.sourceById(sourceId);
      if (sourceConfig == null) continue;
      final source = productSources[sourceId];
      if (source == null) {
        messages.add('no handler for source $sourceId');
        continue;
      }
      final batch = await source.fetchProducts(
        config: config,
        source: sourceConfig,
        options: options,
      );
      if (batch.message != null) messages.add(batch.message!);
      rejected += batch.skippedWithoutGtin;
      for (final record in batch.records) {
        final outcome = store.upsertSharedCatalog(
          record,
          categoryScope: categoryScope,
        );
        switch (outcome) {
          case SharedCatalogRowUpserted():
            written++;
          case SharedCatalogRowRejected(:final reason):
            rejected++;
            reasons.add('${record.gtin.value}: $reason');
        }
      }
    }

    return JobRunResult(
      jobId: config.id,
      domain: config.domain,
      status: written > 0 || messages.isNotEmpty ? 'ok' : 'error',
      rowsWritten: written,
      rowsRejected: rejected,
      message: messages.isEmpty ? null : messages.join('; '),
      rejectionReasons: reasons,
    );
  }

  Future<JobRunResult> _runDiscounts(
    JobConfig config,
    JobRunOptions options,
    JobTriggerContext trigger,
  ) async {
    final ownerId = options.ownerId ?? trigger.actorId;
    if (config.schedule.isOnBehalfOfUser &&
        (ownerId == null || ownerId.isEmpty)) {
      return JobRunResult(
        jobId: config.id,
        domain: config.domain,
        status: 'error',
        rowsWritten: 0,
        rowsRejected: 0,
        message: 'discounts runs system_on_behalf_of_user; pass --owner=<uid>',
      );
    }

    final period = options.period ?? config.schedule.period;
    if (!options.force &&
        !store.periodElapsed(
          jobId: config.id.value,
          period: period,
          ownerId: ownerId,
        )) {
      return JobRunResult(
        jobId: config.id,
        domain: config.domain,
        status: 'skipped_period',
        rowsWritten: 0,
        rowsRejected: 0,
        message:
            'period ${period.name} not elapsed for owner=${ownerId ?? 'system'}',
      );
    }

    final seeds = _seedProducts(config, options);
    if (seeds.isEmpty) {
      return JobRunResult(
        jobId: config.id,
        domain: config.domain,
        status: 'error',
        rowsWritten: 0,
        rowsRejected: 0,
        message:
            'no product seeds; run JobIds.products first or pass --seed-gtin=',
      );
    }

    final sourceIds =
        options.sourceIds ??
        [
          for (final source in config.sources)
            if (source.enabledByDefault) source.id,
        ];

    var written = 0;
    var rejected = 0;
    final reasons = <String>[];
    final messages = <String>[];
    final runOptions = JobRunOptions(
      live: options.live,
      limit: options.limit,
      sourceIds: options.sourceIds,
      ownerId: ownerId,
      period: period,
      seedGtins: options.seedGtins,
      force: options.force,
    );

    for (final seed in seeds) {
      for (final sourceId in sourceIds) {
        final sourceConfig = config.sourceById(sourceId);
        if (sourceConfig == null) continue;
        final source = discountSources[sourceId];
        if (source == null) {
          messages.add('no discount handler for $sourceId');
          continue;
        }
        final batch = await source.fetchDiscounts(
          config: config,
          source: sourceConfig,
          options: runOptions,
          seed: seed,
        );
        if (batch.message != null) messages.add(batch.message!);
        for (final fact in batch.facts) {
          try {
            store.insertDiscount(fact);
            written++;
          } catch (e) {
            rejected++;
            reasons.add('${seed.gtin.value}: $e');
          }
        }
      }
    }

    return JobRunResult(
      jobId: config.id,
      domain: config.domain,
      status: written > 0 || !options.live ? 'ok' : 'ok',
      rowsWritten: written,
      rowsRejected: rejected,
      message: messages.isEmpty
          ? 'seeded from ${seeds.length} products'
          : messages.join('; '),
      rejectionReasons: reasons,
    );
  }

  List<SharedCatalogRecord> _seedProducts(
    JobConfig config,
    JobRunOptions options,
  ) {
    final seedGtins = options.seedGtins;
    if (seedGtins != null && seedGtins.isNotEmpty) {
      return [
        for (final gtin in seedGtins) ?store.getSharedCatalogByGtin(gtin),
      ];
    }
    final seedFrom = config.schedule.seedFrom ?? 'shared_catalog_facts';
    if (seedFrom != 'shared_catalog_facts') {
      return const [];
    }
    final scope = config.scope.categories.first;
    return store.listSharedCatalog(limit: options.limit, categoryScope: scope);
  }

  static String _guessPackageRoot() {
    final candidates = [
      Directory.current.path,
      p.join(Directory.current.path, 'packages', 'jobs'),
      p.normalize(p.join(Directory.current.path, '..')),
    ];
    for (final candidate in candidates) {
      if (File(p.join(candidate, 'pubspec.yaml')).existsSync() &&
          Directory(p.join(candidate, 'config')).existsSync()) {
        return candidate;
      }
    }
    return Directory.current.path;
  }
}

/// Offline discount source for tests / dry validation without network.
final class _FixtureDiscountSource implements DiscountSource {
  const _FixtureDiscountSource();

  @override
  String get id => 'fixture';

  @override
  Future<DiscountSourceBatch> fetchDiscounts({
    required JobConfig config,
    required JobSourceConfig source,
    required JobRunOptions options,
    required SharedCatalogRecord seed,
  }) async {
    // Deterministic local observation — not live market data.
    final now = DateTime.now().toUtc();
    return DiscountSourceBatch(
      facts: [
        DiscountFact(
          gtin: seed.gtin,
          storeId: 'fixture-store',
          ownerId: options.ownerId,
          period: (options.period ?? config.schedule.period).name,
          offerLabel: 'Fixture offer for ${seed.name}',
          priceOre: 1990,
          provenance: SharedCatalogProvenance(
            sourceId: 'fixture',
            confidence: 1.0,
            license: 'internal-fixture',
            retrievedAt: now,
          ),
        ),
      ],
      message: 'fixture discount for ${seed.gtin.value}',
    );
  }
}
