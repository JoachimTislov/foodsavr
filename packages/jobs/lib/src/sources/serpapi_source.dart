/// SerpAPI Google / Shopping client for product discovery and discount search.
///
/// Licensed aggregator API — not a private loyalty reverse-engineer.
/// Never invents GTINs: product rows without a barcode are skipped.
/// Discount rows require a seed GTIN from shared_catalog_facts.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../job_config.dart';
import '../models.dart';
import '../run_options.dart';
import 'secrets.dart';
import 'source.dart';

final class SerpApiProductSource implements ProductSource {
  SerpApiProductSource({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  @override
  String get id => 'serpapi';

  @override
  Future<ProductSourceBatch> fetchProducts({
    required JobConfig config,
    required JobSourceConfig source,
    required JobRunOptions options,
  }) async {
    if (!options.live) {
      return const ProductSourceBatch(
        records: [],
        message: 'serpapi skipped (pass --live)',
      );
    }
    final apiKey = envSecret(source.requiresApiKey ?? 'SERPAPI_API_KEY');
    if (apiKey == null) {
      return const ProductSourceBatch(
        records: [],
        message: 'serpapi skipped (set SERPAPI_API_KEY)',
      );
    }

    final limit = options.limit ?? 20;
    final queries = _productQueries(config);
    final records = <SharedCatalogRecord>[];
    var skipped = 0;
    final now = DateTime.now().toUtc();

    for (final query in queries) {
      if (records.length >= limit) break;
      final uri = Uri.https('serpapi.com', '/search.json', {
        'engine': 'google_shopping',
        'q': query,
        'gl': 'no',
        'hl': 'nb',
        'api_key': apiKey,
        'num': '${limit.clamp(1, 40)}',
      });
      final response = await _client.get(uri);
      if (response.statusCode != 200) {
        return ProductSourceBatch(
          records: records,
          skippedWithoutGtin: skipped,
          message: 'serpapi HTTP ${response.statusCode} for "$query"',
        );
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final shopping =
          (body['shopping_results'] as List<dynamic>? ?? const [])
              .cast<Map<String, dynamic>>();
      for (final item in shopping) {
        if (records.length >= limit) break;
        final gtinRaw = _extractGtin(item);
        if (gtinRaw == null) {
          skipped++;
          continue;
        }
        Gtin gtin;
        try {
          gtin = Gtin(gtinRaw);
        } on FormatException {
          skipped++;
          continue;
        }
        final title = (item['title'] as String?)?.trim();
        if (title == null || title.isEmpty) {
          skipped++;
          continue;
        }
        records.add(
          SharedCatalogRecord(
            gtin: gtin,
            name: title,
            brand: (item['source'] as String?)?.trim(),
            category: config.scope.categories.first,
            provenance: SharedCatalogProvenance(
              sourceId: 'serpapi',
              confidence: 0.55,
              sourceUrl: item['product_link'] as String? ??
                  item['link'] as String?,
              license: 'serpapi-tos',
              retrievedAt: now,
            ),
          ),
        );
      }
    }

    return ProductSourceBatch(
      records: records,
      skippedWithoutGtin: skipped,
      message: 'serpapi google_shopping gl=no',
    );
  }

  List<String> _productQueries(JobConfig config) {
    final categories = config.scope.categories;
    final market = config.scope.market.toUpperCase();
    // Grocery-first; extend categories in YAML without code changes.
    return [
      for (final category in categories)
        'dagligvarer $category $market supermarket EAN',
    ];
  }

  static String? _extractGtin(Map<String, dynamic> item) {
    for (final key in ['gtin', 'ean', 'upc', 'product_id']) {
      final value = item[key];
      if (value is String && RegExp(r'^\d{8,14}$').hasMatch(value.trim())) {
        return value.trim();
      }
      if (value is num) {
        final digits = value.toInt().toString();
        if (RegExp(r'^\d{8,14}$').hasMatch(digits)) return digits;
      }
    }
    final extensions = item['extensions'];
    if (extensions is List) {
      for (final ext in extensions) {
        final text = ext.toString();
        final match = RegExp(r'\b(\d{8}|\d{12,14})\b').firstMatch(text);
        if (match != null) return match.group(1);
      }
    }
    return null;
  }
}

final class SerpApiDiscountSource implements DiscountSource {
  SerpApiDiscountSource({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  @override
  String get id => 'serpapi';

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
        message: 'serpapi skipped (pass --live)',
      );
    }
    final apiKey = envSecret(source.requiresApiKey ?? 'SERPAPI_API_KEY');
    if (apiKey == null) {
      return const DiscountSourceBatch(
        facts: [],
        message: 'serpapi skipped (set SERPAPI_API_KEY)',
      );
    }

    final query = [
      seed.name,
      if (seed.brand != null) seed.brand!,
      'tilbud',
      'Norge',
    ].join(' ');
    final uri = Uri.https('serpapi.com', '/search.json', {
      'engine': 'google_shopping',
      'q': query,
      'gl': 'no',
      'hl': 'nb',
      'api_key': apiKey,
      'num': '10',
    });
    final response = await _client.get(uri);
    if (response.statusCode != 200) {
      return DiscountSourceBatch(
        facts: const [],
        message: 'serpapi HTTP ${response.statusCode}',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final shopping = (body['shopping_results'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final now = DateTime.now().toUtc();
    final period = (options.period ?? config.schedule.period).name;
    final facts = <DiscountFact>[];

    for (final item in shopping) {
      final priceOre = _priceToOre(item['extracted_price'] ?? item['price']);
      if (priceOre == null) continue;
      final store = (item['source'] as String?)?.trim();
      if (store == null || store.isEmpty) continue;
      facts.add(
        DiscountFact(
          gtin: seed.gtin,
          storeId: store,
          ownerId: options.ownerId,
          period: period,
          offerLabel: (item['title'] as String?)?.trim(),
          priceOre: priceOre,
          provenance: SharedCatalogProvenance(
            sourceId: 'serpapi',
            confidence: 0.5,
            sourceUrl: item['product_link'] as String? ?? item['link'] as String?,
            license: 'serpapi-tos',
            retrievedAt: now,
          ),
        ),
      );
    }

    return DiscountSourceBatch(
      facts: facts,
      message: 'serpapi shopping for ${seed.gtin.value}',
    );
  }

  /// Parses SerpAPI price fields into integer øre. Returns null if unknown.
  static int? _priceToOre(Object? raw) {
    if (raw is num) {
      return (raw * 100).round();
    }
    if (raw is String) {
      final cleaned = raw
          .replaceAll(RegExp(r'[^\d,.\-]'), '')
          .replaceAll(',', '.');
      final value = double.tryParse(cleaned);
      if (value == null) return null;
      return (value * 100).round();
    }
    return null;
  }
}
