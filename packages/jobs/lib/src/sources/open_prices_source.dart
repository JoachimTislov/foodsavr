/// Open Prices (Open Food Facts) — free ODbL crowd-sourced prices.
///
/// Public API: https://prices.openfoodfacts.org/api/v1/
/// Norway has tens of thousands of NOK observations. No API key.
/// Prefer discounted rows for the discounts job; never invent prices.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../job_config.dart';
import '../models.dart';
import '../run_options.dart';
import 'source.dart';

const _userAgent =
    'FoodSavrJobs/0.1 (catalog enrichment; local prototype; https://github.com/JoachimTislov/foodsavr)';

Future<http.Response?> openPricesGetWithRetry(
  http.Client client,
  Uri uri,
) async {
  http.Response? last;
  for (var attempt = 0; attempt < 4; attempt++) {
    try {
      last = await client
          .get(
            uri,
            headers: {'User-Agent': _userAgent, 'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 45));
      if (last.statusCode == 200) return last;
      if (last.statusCode != 503 &&
          last.statusCode != 504 &&
          last.statusCode != 429) {
        return last;
      }
    } on Exception {
      last = null;
    }
    await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
  }
  return last;
}

final class OpenPricesProductSource implements ProductSource {
  OpenPricesProductSource({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  @override
  String get id => 'openprices';

  @override
  Future<ProductSourceBatch> fetchProducts({
    required JobConfig config,
    required JobSourceConfig source,
    required JobRunOptions options,
  }) async {
    if (!options.live) {
      return const ProductSourceBatch(
        records: [],
        message: 'openprices skipped (pass --live)',
      );
    }

    final limit = (options.limit ?? 100).clamp(1, 100);
    final uri = Uri.https('prices.openfoodfacts.org', '/api/v1/prices', {
      'currency': 'NOK',
      'location__osm_address_country_code': 'NO',
      'order_by': '-date',
      'size': '$limit',
    });

    final response = await openPricesGetWithRetry(_client, uri);
    if (response == null || response.statusCode != 200) {
      return ProductSourceBatch(
        records: const [],
        message: 'openprices HTTP ${response?.statusCode ?? 'timeout'}',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final items = (body['items'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final now = DateTime.now().toUtc();
    final seen = <String>{};
    final records = <SharedCatalogRecord>[];
    var skipped = 0;

    for (final item in items) {
      if (records.length >= limit) break;
      final code = (item['product_code'] as String?)?.trim() ?? '';
      if (code.isEmpty || !seen.add(code)) {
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
      final product = item['product'] as Map<String, dynamic>?;
      final name =
          (product?['product_name'] as String?)?.trim() ??
          (item['product_name'] as String?)?.trim();
      if (name == null || name.isEmpty) {
        skipped++;
        continue;
      }
      final brandRaw = product?['brands'] as String?;
      final brand = brandRaw == null || brandRaw.trim().isEmpty
          ? null
          : brandRaw.split(',').first.trim();
      records.add(
        SharedCatalogRecord(
          gtin: gtin,
          name: name,
          brand: brand,
          category: config.scope.categories.first,
          provenance: SharedCatalogProvenance(
            sourceId: 'openprices',
            confidence: 0.75,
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
      message: 'openprices NOK/NO size=$limit total=${body['total']}',
    );
  }
}

final class OpenPricesDiscountSource implements DiscountSource {
  OpenPricesDiscountSource({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  /// One Norway discounted-price page cached for the run (avoids N seed calls).
  List<Map<String, dynamic>>? _norwayDiscountedCache;
  String? _norwayDiscountedError;

  @override
  String get id => 'openprices';

  @override
  Future<DiscountSourceBatch> fetchDiscounts({
    required JobConfig config,
    required JobSourceConfig source,
    required JobRunOptions options,
    required SharedCatalogRecord seed,
  }) async {
    if (!options.live) {
      return const DiscountSourceBatch(
        facts: [],
        message: 'openprices skipped (pass --live)',
      );
    }

    // First try the bulk Norway discounted page (one HTTP call per job run).
    final bulk = await _factsFromNorwayCache(
      seed: seed,
      config: config,
      options: options,
    );
    if (bulk.facts.isNotEmpty) return bulk;

    // If the bulk call already timed out / 5xx, do not hammer per-seed endpoints.
    if (_norwayDiscountedError != null) {
      return DiscountSourceBatch(
        facts: const [],
        message: '$_norwayDiscountedError (skip per-seed)',
      );
    }

    // Prefer discounted observations; fall back to any recent NOK price.
    final discounted = await _fetchForSeed(
      seed: seed,
      config: config,
      options: options,
      discountedOnly: true,
    );
    if (discounted.facts.isNotEmpty) return discounted;
    return _fetchForSeed(
      seed: seed,
      config: config,
      options: options,
      discountedOnly: false,
    );
  }

  Future<DiscountSourceBatch> _factsFromNorwayCache({
    required SharedCatalogRecord seed,
    required JobConfig config,
    required JobRunOptions options,
  }) async {
    if (_norwayDiscountedCache == null && _norwayDiscountedError == null) {
      final uri = Uri.https('prices.openfoodfacts.org', '/api/v1/prices', {
        'currency': 'NOK',
        'location__osm_address_country_code': 'NO',
        'price_is_discounted': 'true',
        'order_by': '-date',
        'size': '100',
      });
      final response = await openPricesGetWithRetry(_client, uri);
      if (response == null || response.statusCode != 200) {
        _norwayDiscountedError =
            'openprices bulk HTTP ${response?.statusCode ?? 'timeout'}';
        _norwayDiscountedCache = const [];
      } else {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        _norwayDiscountedCache = (body['items'] as List<dynamic>? ?? const [])
            .cast<Map<String, dynamic>>();
      }
    }

    final items = _norwayDiscountedCache ?? const <Map<String, dynamic>>[];
    final matches = [
      for (final item in items)
        if ((item['product_code'] as String?)?.trim() == seed.gtin.value) item,
    ];
    if (matches.isEmpty) {
      return DiscountSourceBatch(
        facts: const [],
        message:
            _norwayDiscountedError ??
            'openprices bulk miss for ${seed.gtin.value}',
      );
    }

    final now = DateTime.now().toUtc();
    final period = (options.period ?? config.schedule.period).name;
    final facts = <DiscountFact>[];
    for (final item in matches) {
      final price = item['price'];
      if (price is! num) continue;
      final location = item['location'] as Map<String, dynamic>?;
      final store =
          (location?['osm_brand'] as String?)?.trim() ??
          (location?['osm_name'] as String?)?.trim() ??
          'openprices-no';
      final without = item['price_without_discount'];
      facts.add(
        DiscountFact(
          gtin: seed.gtin,
          storeId: store,
          ownerId: options.ownerId,
          period: period,
          offerLabel: without is num
              ? '${seed.name} tilbud (${without.toString()} → ${price.toString()} NOK)'
              : '${seed.name} tilbud',
          priceOre: (price * 100).round(),
          currency: (item['currency'] as String?) ?? 'NOK',
          validFrom: _parseDate(item['date'] as String?),
          provenance: SharedCatalogProvenance(
            sourceId: 'openprices',
            confidence: 0.7,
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
      message: 'openprices bulk ${facts.length} for ${seed.gtin.value}',
    );
  }

  Future<DiscountSourceBatch> _fetchForSeed({
    required SharedCatalogRecord seed,
    required JobConfig config,
    required JobRunOptions options,
    required bool discountedOnly,
  }) async {
    final params = <String, String>{
      'product_code': seed.gtin.value,
      'currency': 'NOK',
      'order_by': '-date',
      'size': '10',
    };
    if (discountedOnly) {
      params['price_is_discounted'] = 'true';
    }
    final uri = Uri.https('prices.openfoodfacts.org', '/api/v1/prices', params);
    final response = await openPricesGetWithRetry(_client, uri);
    if (response == null || response.statusCode != 200) {
      return DiscountSourceBatch(
        facts: const [],
        message:
            'openprices HTTP ${response?.statusCode ?? 'timeout'} for ${seed.gtin.value}',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final items = (body['items'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final now = DateTime.now().toUtc();
    final period = (options.period ?? config.schedule.period).name;
    final facts = <DiscountFact>[];

    for (final item in items) {
      final price = item['price'];
      if (price is! num) continue;
      final location = item['location'] as Map<String, dynamic>?;
      final store =
          (location?['osm_brand'] as String?)?.trim() ??
          (location?['osm_name'] as String?)?.trim() ??
          'openprices-no';
      final isDiscounted = item['price_is_discounted'] == true;
      final without = item['price_without_discount'];
      final label = isDiscounted
          ? (without is num
                ? '${seed.name} tilbud (${without.toString()} → ${price.toString()} NOK)'
                : '${seed.name} tilbud')
          : '${seed.name} observed price';
      facts.add(
        DiscountFact(
          gtin: seed.gtin,
          storeId: store,
          ownerId: options.ownerId,
          period: period,
          offerLabel: label,
          priceOre: (price * 100).round(),
          currency: (item['currency'] as String?) ?? 'NOK',
          validFrom: _parseDate(item['date'] as String?),
          provenance: SharedCatalogProvenance(
            sourceId: 'openprices',
            confidence: isDiscounted ? 0.7 : 0.55,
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
      message: facts.isEmpty
          ? 'openprices no NOK rows for ${seed.gtin.value}'
          : 'openprices ${facts.length} NOK row(s) for ${seed.gtin.value}'
                '${discountedOnly ? ' (discounted)' : ''}',
    );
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
