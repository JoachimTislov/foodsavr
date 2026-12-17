/// Local fixture product source (CI / offline).
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../job_config.dart';
import '../models.dart';
import '../run_options.dart';
import 'source.dart';

final class FixtureProductSource implements ProductSource {
  FixtureProductSource({required this.packageRoot});

  final String packageRoot;

  @override
  String get id => 'fixture';

  @override
  Future<ProductSourceBatch> fetchProducts({
    required JobConfig config,
    required JobSourceConfig source,
    required JobRunOptions options,
  }) async {
    final relative = source.path ?? 'fixtures/products_seed.json';
    final file = File(p.join(packageRoot, relative));
    if (!file.existsSync()) {
      return ProductSourceBatch(
        records: const [],
        message: 'fixture file missing: ${file.path}',
      );
    }
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final products = (json['products'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final records = <SharedCatalogRecord>[];
    for (final raw in products) {
      try {
        records.add(SharedCatalogRecord.fromJson(raw));
      } on FormatException {
        // skip invalid fixture rows
      }
    }
    final limit = options.limit;
    final sliced =
        limit == null ? records : records.take(limit).toList(growable: false);
    return ProductSourceBatch(
      records: sliced,
      message: 'fixture ${file.path}',
    );
  }
}
