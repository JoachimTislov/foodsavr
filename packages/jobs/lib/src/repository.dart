/// SQLite store for job enrichment facts.
library;

import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'models.dart';
import 'run_options.dart';
import 'schema.dart';

sealed class SharedCatalogUpsertResult {
  const SharedCatalogUpsertResult();
}

final class SharedCatalogRowUpserted extends SharedCatalogUpsertResult {
  const SharedCatalogRowUpserted({required this.created});
  final bool created;
}

final class SharedCatalogRowRejected extends SharedCatalogUpsertResult {
  const SharedCatalogRowRejected(this.reason);
  final String reason;
}

final class SqliteJobsStore {
  SqliteJobsStore._(this._db);

  final Database _db;

  factory SqliteJobsStore.open(String path) {
    if (path != ':memory:') {
      final parent = File(path).parent;
      if (!parent.existsSync()) {
        parent.createSync(recursive: true);
      }
    }
    final db = sqlite3.open(path);
    final store = SqliteJobsStore._(db);
    store._applyMigrations();
    return store;
  }

  void close() => _db.dispose();

  Database get database => _db;

  int get schemaVersion {
    final rows = _db.select(
      'SELECT COALESCE(MAX(version), 0) AS v FROM schema_migrations',
    );
    return rows.first['v'] as int;
  }

  SharedCatalogUpsertResult upsertSharedCatalog(
    SharedCatalogRecord record, {
    String categoryScope = 'grocery',
    DateTime? now,
  }) {
    final rejection = _validateProduct(record);
    if (rejection != null) return rejection;

    final existing = _db.select(
      'SELECT gtin FROM shared_catalog_facts WHERE gtin = ?',
      [record.gtin.value],
    );
    final created = existing.isEmpty;
    final updatedAt = (now ?? DateTime.now().toUtc()).toIso8601String();
    _db.execute(
      '''
INSERT INTO shared_catalog_facts (
  gtin, name, brand, category, net_content, unit,
  source_id, confidence, source_url, license, retrieved_at, updated_at,
  category_scope
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(gtin) DO UPDATE SET
  name = excluded.name,
  brand = excluded.brand,
  category = excluded.category,
  net_content = excluded.net_content,
  unit = excluded.unit,
  source_id = excluded.source_id,
  confidence = excluded.confidence,
  source_url = excluded.source_url,
  license = excluded.license,
  retrieved_at = excluded.retrieved_at,
  updated_at = excluded.updated_at,
  category_scope = excluded.category_scope
''',
      [
        record.gtin.value,
        record.name,
        record.brand,
        record.category,
        record.netContent,
        record.unit,
        record.provenance.sourceId,
        record.provenance.confidence,
        record.provenance.sourceUrl,
        record.provenance.license,
        record.provenance.retrievedAt?.toUtc().toIso8601String(),
        updatedAt,
        categoryScope,
      ],
    );
    return SharedCatalogRowUpserted(created: created);
  }

  SharedCatalogRecord? getSharedCatalogByGtin(Gtin gtin) {
    final rows = _db.select(
      'SELECT * FROM shared_catalog_facts WHERE gtin = ?',
      [gtin.value],
    );
    if (rows.isEmpty) return null;
    return _recordFromRow(rows.first);
  }

  List<SharedCatalogRecord> listSharedCatalog({
    int? limit,
    String? categoryScope,
  }) {
    final sql = StringBuffer('SELECT * FROM shared_catalog_facts');
    final args = <Object?>[];
    if (categoryScope != null) {
      sql.write(' WHERE category_scope = ?');
      args.add(categoryScope);
    }
    sql.write(' ORDER BY gtin ASC');
    if (limit != null) sql.write(' LIMIT $limit');
    return [
      for (final row in _db.select(sql.toString(), args)) _recordFromRow(row),
    ];
  }

  int sharedCatalogCount({String? categoryScope}) {
    if (categoryScope == null) {
      final rows = _db.select('SELECT COUNT(*) AS c FROM shared_catalog_facts');
      return rows.first['c'] as int;
    }
    final rows = _db.select(
      'SELECT COUNT(*) AS c FROM shared_catalog_facts WHERE category_scope = ?',
      [categoryScope],
    );
    return rows.first['c'] as int;
  }

  void insertDiscount(DiscountFact fact, {DateTime? now}) {
    if (fact.provenance.sourceId.trim().isEmpty) {
      throw ArgumentError('discount provenance.sourceId is required');
    }
    if (fact.provenance.confidence < 0 || fact.provenance.confidence > 1) {
      throw ArgumentError('discount provenance.confidence out of range');
    }
    if (fact.priceOre != null && fact.priceOre! < 0) {
      throw ArgumentError('priceOre must be >= 0');
    }
    final updatedAt = (now ?? DateTime.now().toUtc()).toIso8601String();
    _db.execute(
      '''
INSERT INTO discount_facts (
  gtin, store_id, offer_label, price_ore, valid_from, valid_to,
  source_id, confidence, source_url, license, retrieved_at, updated_at,
  owner_id, period, currency
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      [
        fact.gtin.value,
        fact.storeId,
        fact.offerLabel,
        fact.priceOre,
        fact.validFrom?.toUtc().toIso8601String(),
        fact.validTo?.toUtc().toIso8601String(),
        fact.provenance.sourceId,
        fact.provenance.confidence,
        fact.provenance.sourceUrl,
        fact.provenance.license,
        fact.provenance.retrievedAt?.toUtc().toIso8601String(),
        updatedAt,
        fact.ownerId,
        fact.period,
        fact.currency,
      ],
    );
  }

  int discountFactsCount({String? ownerId}) {
    if (ownerId == null) {
      final rows = _db.select('SELECT COUNT(*) AS c FROM discount_facts');
      return rows.first['c'] as int;
    }
    final rows = _db.select(
      'SELECT COUNT(*) AS c FROM discount_facts WHERE owner_id = ?',
      [ownerId],
    );
    return rows.first['c'] as int;
  }

  /// Latest successful run for period gating.
  DateTime? lastSuccessfulRun({
    required String jobId,
    String? ownerId,
    String? period,
  }) {
    final rows = _db.select(
      '''
SELECT finished_at FROM job_runs
WHERE job_id = ? AND status IN ('ok', 'stub')
  AND (? IS NULL OR owner_id = ?)
  AND (? IS NULL OR period = ?)
ORDER BY id DESC LIMIT 1
''',
      [jobId, ownerId, ownerId, period, period],
    );
    if (rows.isEmpty) return null;
    final raw = rows.first['finished_at'] as String?;
    if (raw == null) return null;
    return DateTime.parse(raw);
  }

  bool periodElapsed({
    required String jobId,
    required JobPeriod period,
    String? ownerId,
    DateTime? now,
  }) {
    final last = lastSuccessfulRun(
      jobId: jobId,
      ownerId: ownerId,
      period: period.name,
    );
    if (last == null) return true;
    final clock = now ?? DateTime.now().toUtc();
    return clock.difference(last) >= period.duration;
  }

  int recordJobRun({
    required String jobId,
    required String domain,
    required String triggerKind,
    required DateTime startedAt,
    required String status,
    int rowsWritten = 0,
    int rowsRejected = 0,
    String? message,
    DateTime? finishedAt,
    String? ownerId,
    String? period,
  }) {
    _db.execute(
      '''
INSERT INTO job_runs (
  job_id, domain, trigger_kind, started_at, finished_at,
  rows_written, rows_rejected, status, message, owner_id, period
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      [
        jobId,
        domain,
        triggerKind,
        startedAt.toUtc().toIso8601String(),
        finishedAt?.toUtc().toIso8601String(),
        rowsWritten,
        rowsRejected,
        status,
        message,
        ownerId,
        period,
      ],
    );
    return _db.lastInsertRowId;
  }

  SharedCatalogRowRejected? _validateProduct(SharedCatalogRecord record) {
    if (record.name.trim().isEmpty) {
      return const SharedCatalogRowRejected('name must not be blank');
    }
    if (record.provenance.sourceId.trim().isEmpty) {
      return const SharedCatalogRowRejected('provenance.sourceId is required');
    }
    if (record.provenance.confidence < 0 || record.provenance.confidence > 1) {
      return const SharedCatalogRowRejected(
        'provenance.confidence must be between 0 and 1',
      );
    }
    if (record.netContent != null && record.netContent! <= 0) {
      return const SharedCatalogRowRejected('netContent must be positive');
    }
    return null;
  }

  SharedCatalogRecord _recordFromRow(Row row) {
    return SharedCatalogRecord(
      gtin: Gtin(row['gtin'] as String),
      name: row['name'] as String,
      brand: row['brand'] as String?,
      category: row['category'] as String?,
      netContent: (row['net_content'] as num?)?.toDouble(),
      unit: row['unit'] as String?,
      provenance: SharedCatalogProvenance(
        sourceId: row['source_id'] as String,
        confidence: (row['confidence'] as num).toDouble(),
        sourceUrl: row['source_url'] as String?,
        license: row['license'] as String?,
        retrievedAt: row['retrieved_at'] == null
            ? null
            : DateTime.parse(row['retrieved_at'] as String),
      ),
    );
  }

  void _applyMigrations() {
    _db.execute('''
CREATE TABLE IF NOT EXISTS schema_migrations (
  version INTEGER PRIMARY KEY NOT NULL,
  applied_at TEXT NOT NULL
)
''');
    final current = schemaVersion;
    final versions = jobsMigrations.keys.toList()..sort();
    for (final version in versions) {
      if (version <= current) continue;
      _db.execute('BEGIN');
      try {
        for (final statement in jobsMigrations[version]!) {
          _db.execute(statement);
        }
        _db.execute(
          'INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?)',
          [version, DateTime.now().toUtc().toIso8601String()],
        );
        _db.execute('COMMIT');
      } catch (_) {
        _db.execute('ROLLBACK');
        rethrow;
      }
    }
  }
}
