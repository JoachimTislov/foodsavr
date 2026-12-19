/// Open Prices ODbL dump (parquet → local JSON) — free, no API key.
///
/// Use when the live Open Prices API is unreachable. Populate via:
///   huggingface.co/datasets/openfoodfacts/open-prices (prices.parquet)
/// then extract Norway/NOK rows into `.data/openprices_no_*.json`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../job_config.dart';
import '../models.dart';
import '../run_options.dart';
import 'source.dart';

final class OpenPricesDumpProductSource implements ProductSource {
  OpenPricesDumpProductSource({String? packageRoot})
    : packageRoot = packageRoot ?? Directory.current.path;

  final String packageRoot;

  @override
  String get id => 'openprices_dump';

  @override
  Future<ProductSourceBatch> fetchProducts({
    required JobConfig config,
    required JobSourceConfig source,
    required JobRunOptions options,
  }) async {
    final path =
        source.path ??
        p.join(packageRoot, '.data', 'openprices_no_products.json');
    final file = File(path);
    if (!file.existsSync()) {
      return ProductSourceBatch(
        records: const [],
        message: 'openprices_dump missing $path (extract from prices.parquet)',
      );
    }

    final limit = options.limit ?? 500;
    final raw = jsonDecode(await file.readAsString()) as List<dynamic>;
    final now = DateTime.now().toUtc();
    final records = <SharedCatalogRecord>[];
    var skipped = 0;

    for (final item in raw.cast<Map<String, dynamic>>()) {
      if (records.length >= limit) break;
      final code = (item['gtin'] as String?)?.trim() ?? '';
      if (code.isEmpty) {
        skipped++;
        continue;
      }
      Gtin gtin;
      try {
        gtin = Gtin(code);
      } on FormatException {
        skipped++;
        continue;
      }
      final name = (item['name'] as String?)?.trim();
      if (name == null || name.isEmpty) {
        skipped++;
        continue;
      }
      final brand = (item['brand'] as String?)?.trim();
      records.add(
        SharedCatalogRecord(
          gtin: gtin,
          name: name,
          brand: brand == null || brand.isEmpty ? null : brand,
          category: config.scope.categories.first,
          provenance: SharedCatalogProvenance(
            sourceId: 'openprices_dump',
            confidence: 0.8,
            sourceUrl: 'https://prices.openfoodfacts.org/products/$code',
            license: 'ODbL',
            retrievedAt: now,
          ),
        ),
      );
    }

    return ProductSourceBatch(
      records: records,
      skippedWithoutGtin: skipped,
      message: 'openprices_dump products from $path (${records.length})',
    );
  }
}

final class OpenPricesDumpDiscountSource implements DiscountSource {
  OpenPricesDumpDiscountSource({String? packageRoot})
    : packageRoot = packageRoot ?? Directory.current.path;

  final String packageRoot;

  Map<String, List<Map<String, dynamic>>>? _byGtin;
  String? _loadError;

  @override
  String get id => 'openprices_dump';

  @override
  Future<DiscountSourceBatch> fetchDiscounts({
    required JobConfig config,
    required JobSourceConfig source,
    required JobRunOptions options,
    required SharedCatalogRecord seed,
  }) async {
    await _ensureLoaded(source);
    if (_loadError != null) {
      return DiscountSourceBatch(facts: const [], message: _loadError);
    }
    final matches = _byGtin?[seed.gtin.value] ?? const [];
    if (matches.isEmpty) {
      return DiscountSourceBatch(
        facts: const [],
        message: 'openprices_dump miss for ${seed.gtin.value}',
      );
    }

    final now = DateTime.now().toUtc();
    final period = (options.period ?? config.schedule.period).name;
    final facts = <DiscountFact>[];
    for (final item in matches) {
      final price = item['price'];
      if (price is! num) continue;
      final store = (item['store'] as String?)?.trim() ?? 'openprices-no';
      final without = item['price_without_discount'];
      final name = seed.name;
      facts.add(
        DiscountFact(
          gtin: seed.gtin,
          storeId: store,
          ownerId: options.ownerId,
          period: period,
          offerLabel: without is num
              ? '$name tilbud (${without.toString()} → ${price.toString()} NOK)'
              : '$name tilbud',
          priceOre: (price * 100).round(),
          currency: (item['currency'] as String?) ?? 'NOK',
          validFrom: _parseDate(item['date'] as String?),
          provenance: SharedCatalogProvenance(
            sourceId: 'openprices_dump',
            confidence: 0.75,
            sourceUrl:
                'https://prices.openfoodfacts.org/products/${seed.gtin.value}',
            license: 'ODbL',
            retrievedAt: now,
          ),
        ),
      );
    }
    return DiscountSourceBatch(
      facts: facts,
      message: 'openprices_dump ${facts.length} for ${seed.gtin.value}',
    );
  }

  Future<void> _ensureLoaded(JobSourceConfig source) async {
    if (_byGtin != null || _loadError != null) return;
    final path =
        source.path ??
        p.join(packageRoot, '.data', 'openprices_no_discounts.json');
    final file = File(path);
    if (!file.existsSync()) {
      _loadError =
          'openprices_dump missing $path (extract from prices.parquet)';
      _byGtin = const {};
      return;
    }
    final raw = jsonDecode(await file.readAsString()) as List<dynamic>;
    final map = <String, List<Map<String, dynamic>>>{};
    for (final item in raw.cast<Map<String, dynamic>>()) {
      final code = (item['product_code'] as String?)?.trim();
      if (code == null || code.isEmpty) continue;
      map.putIfAbsent(code, () => []).add(item);
    }
    _byGtin = map;
  }

  static DateTime? _parseDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return DateTime.parse(raw).toUtc();
    } on FormatException {
      return null;
    }
  }
}
