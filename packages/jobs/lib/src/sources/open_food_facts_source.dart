/// Open Food Facts — primary open GTIN seed for Norway groceries (ODbL).
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../job_config.dart';
import '../models.dart';
import '../run_options.dart';
import 'source.dart';

final class OpenFoodFactsProductSource implements ProductSource {
  OpenFoodFactsProductSource({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  @override
  String get id => 'openfoodfacts';

  @override
  Future<ProductSourceBatch> fetchProducts({
    required JobConfig config,
    required JobSourceConfig source,
    required JobRunOptions options,
  }) async {
    if (!options.live) {
      return const ProductSourceBatch(
        records: [],
        message: 'openfoodfacts skipped (pass --live)',
      );
    }

    final limit = options.limit ?? 100;
    final pageSize = limit.clamp(1, 100);
    final uri = Uri.https('world.openfoodfacts.org', '/cgi/search.pl', {
      'action': 'process',
      'tagtype_0': 'countries',
      'tag_contains_0': 'contains',
      'tag_0': 'norway',
      'page_size': '$pageSize',
      'page': '1',
      'json': '1',
      'fields':
          'code,product_name,product_name_nb,brands,quantity,categories_tags',
    });

    final response = await _client.get(
      uri,
      headers: {
        'User-Agent': 'FoodSavrJobs/0.1 (shared-catalog enrichment; local)',
        'Accept': 'application/json',
      },
    );
    if (response.statusCode != 200) {
      return ProductSourceBatch(
        records: const [],
        message: 'openfoodfacts HTTP ${response.statusCode}',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final products = (body['products'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final records = <SharedCatalogRecord>[];
    var skipped = 0;
    final now = DateTime.now().toUtc();

    for (final product in products) {
      if (records.length >= limit) break;
      final code = (product['code'] as String?)?.trim() ?? '';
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
      final name = _pickName(product);
      if (name == null) {
        skipped++;
        continue;
      }
      final brandRaw = product['brands'] as String?;
      final brand = brandRaw == null || brandRaw.trim().isEmpty
          ? null
          : brandRaw.split(',').first.trim();
      final category = _groceryCategory(product['categories_tags']);
      // Scope: groceries first — skip clear non-food when grocery is in scope.
      if (config.scope.includesCategory('grocery') &&
          _clearlyNonFood(product['categories_tags'])) {
        skipped++;
        continue;
      }
      final quantity = product['quantity'] as String?;
      final parsedQty = _parseQuantity(quantity);
      records.add(
        SharedCatalogRecord(
          gtin: gtin,
          name: name,
          brand: brand,
          category: category,
          netContent: parsedQty?.$1,
          unit: parsedQty?.$2,
          provenance: SharedCatalogProvenance(
            sourceId: 'openfoodfacts',
            confidence: _confidence(product),
            sourceUrl: 'https://world.openfoodfacts.org/product/$code',
            license: 'ODbL',
            retrievedAt: now,
          ),
        ),
      );
    }

    return ProductSourceBatch(
      records: records,
      skippedWithoutGtin: skipped,
      message: 'openfoodfacts norway page_size=$pageSize',
    );
  }

  static String? _pickName(Map<String, dynamic> product) {
    for (final key in ['product_name_nb', 'product_name']) {
      final value = (product[key] as String?)?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  static String? _groceryCategory(Object? tags) {
    if (tags is! List) return 'grocery';
    for (final tag in tags) {
      final value = tag.toString();
      if (value.contains('en:beverages')) return 'beverages';
      if (value.contains('en:dairy')) return 'dairy';
      if (value.contains('en:breads')) return 'bread';
      if (value.contains('en:meats')) return 'meat';
    }
    return 'grocery';
  }

  static bool _clearlyNonFood(Object? tags) {
    if (tags is! List) return false;
    const nonFood = [
      'en:open-beauty-facts',
      'en:open-products-facts',
      'en:cigarettes',
      'en:non-food-products',
    ];
    for (final tag in tags) {
      final value = tag.toString();
      for (final needle in nonFood) {
        if (value.contains(needle)) return true;
      }
    }
    return false;
  }

  static double _confidence(Map<String, dynamic> product) {
    var score = 0.7;
    if ((product['product_name_nb'] as String?)?.trim().isNotEmpty == true) {
      score += 0.1;
    }
    if ((product['brands'] as String?)?.trim().isNotEmpty == true) {
      score += 0.05;
    }
    if ((product['quantity'] as String?)?.trim().isNotEmpty == true) {
      score += 0.05;
    }
    return score.clamp(0.0, 1.0);
  }

  static (double, String)? _parseQuantity(String? raw) {
    if (raw == null) return null;
    final match = RegExp(
      r'([\d.,]+)\s*(g|kg|ml|l|cl|pcs|stk)?',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    if (match == null) return null;
    final amount = double.tryParse(match.group(1)!.replaceAll(',', '.'));
    if (amount == null || amount <= 0) return null;
    final unit = (match.group(2) ?? 'g').toLowerCase();
    return (amount, unit == 'stk' ? 'pcs' : unit);
  }
}
