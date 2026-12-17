/// Seed / dry-run CLI for the shared catalog.
///
/// Usage:
///   dart run scripts/catalogue/seed_shared_catalog.dart --fixture
///   dart run scripts/catalogue/seed_shared_catalog.dart --off [--limit=50]
///   dart run scripts/catalogue/seed_shared_catalog.dart --matvaretabellen
library;

import 'dart:convert';
import 'dart:io';

import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/shared_catalog.dart';
import 'package:foodsavr/contracts/shared_catalog_command.dart';
import 'package:foodsavr/domains/catalogue/src/memory_shared_catalog_api.dart';
import 'package:http/http.dart' as http;

Future<void> main(List<String> args) async {
  final fixture = args.contains('--fixture');
  final off = args.contains('--off');
  final matvare = args.contains('--matvaretabellen');
  final limit = _intFlag(args, 'limit') ?? 50;

  if (!fixture && !off && !matvare) {
    stderr.writeln(
      'Specify --fixture, --off, and/or --matvaretabellen. See '
      'doc/catalogue/shared-catalog.md',
    );
    exitCode = 64;
    return;
  }

  final catalogue = MemorySharedCatalogApi();
  var upserted = 0;

  if (fixture) {
    final file = File('assets/seed/shared_catalog_seed.json');
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final products = (json['products'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map(SharedCatalogRecord.fromJson);
    upserted += await catalogue.loadSeed(products);
    stdout.writeln('Fixture: loaded $upserted records');
  }

  if (off) {
    upserted += await _seedOpenFoodFacts(catalogue, limit: limit);
  }

  if (matvare) {
    await _exportMatvaretabellenReference();
  }

  final listed = await catalogue.list(limit: 1);
  if (listed.isNotEmpty) {
    final sample = await catalogue.getByGtin(listed.first.gtin);
    if (sample != null) {
      stdout.writeln(
        'Sample query ${sample.gtin.value}: ${sample.name} '
        '(${sample.provenance.sourceId}, '
        'confidence=${sample.provenance.confidence})',
      );
    }
  }
  stdout.writeln('Shared catalog size: ${(await catalogue.list()).length}');
}

int? _intFlag(List<String> args, String name) {
  for (final arg in args) {
    if (arg.startsWith('--$name=')) {
      return int.tryParse(arg.substring(name.length + 3));
    }
  }
  return null;
}

Future<int> _seedOpenFoodFacts(
  MemorySharedCatalogApi catalogue, {
  required int limit,
}) async {
  final uri = Uri.https('world.openfoodfacts.org', '/cgi/search.pl', {
    'action': 'process',
    'tagtype_0': 'countries',
    'tag_contains_0': 'contains',
    'tag_0': 'norway',
    'page_size': '$limit',
    'json': '1',
    'fields': 'code,product_name,brands,quantity,categories_tags',
  });
  stdout.writeln('Fetching Open Food Facts: $uri');
  final response = await http.get(
    uri,
    headers: {'User-Agent': 'FoodSavrSharedCatalogSeed/0.1 (local; research)'},
  );
  if (response.statusCode != 200) {
    stderr.writeln('OFF HTTP ${response.statusCode}');
    return 0;
  }
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  final products = (body['products'] as List<dynamic>? ?? const [])
      .cast<Map<String, dynamic>>();
  var count = 0;
  final now = DateTime.now().toUtc();
  for (final product in products) {
    final code = (product['code'] as String?)?.trim();
    final name = (product['product_name'] as String?)?.trim();
    if (code == null || code.isEmpty || name == null || name.isEmpty) {
      continue;
    }
    late final Gtin gtin;
    try {
      gtin = Gtin(code);
    } on FormatException {
      continue;
    }
    final brands = (product['brands'] as String?)?.trim();
    final quantity = (product['quantity'] as String?)?.trim();
    final categories = product['categories_tags'];
    final category = categories is List && categories.isNotEmpty
        ? categories.first.toString()
        : null;
    final parsed = _parseQuantity(quantity);
    final record = SharedCatalogRecord(
      gtin: gtin,
      name: name,
      brand: brands == null || brands.isEmpty
          ? null
          : brands.split(',').first.trim(),
      category: category,
      netContent: parsed?.$1,
      unit: parsed?.$2,
      provenance: SharedCatalogProvenance(
        sourceId: 'openfoodfacts',
        confidence: _offConfidence(
          name: name,
          brand: brands,
          quantity: quantity,
        ),
        sourceUrl: 'https://world.openfoodfacts.org/product/$code',
        license: 'ODbL',
        retrievedAt: now,
      ),
    );
    final outcome = await catalogue.upsert(
      UpsertSharedCatalogCommand(
        operationId: OperationId('off:$code'),
        record: record,
        occurredAt: now,
      ),
    );
    if (outcome is SharedCatalogUpserted) count++;
  }
  stdout.writeln('Open Food Facts: upserted $count records');
  return count;
}

double _offConfidence({
  required String name,
  required String? brand,
  required String? quantity,
}) {
  var score = 0.55;
  if (name.length >= 3) score += 0.15;
  if (brand != null && brand.trim().isNotEmpty) score += 0.1;
  if (quantity != null && quantity.trim().isNotEmpty) score += 0.1;
  return score.clamp(0.0, 1.0);
}

(double, String)? _parseQuantity(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final match = RegExp(
    r'([\d]+(?:[.,][\d]+)?)\s*(g|kg|ml|l|cl)\b',
    caseSensitive: false,
  ).firstMatch(raw);
  if (match == null) return null;
  final amount = double.tryParse(match.group(1)!.replaceAll(',', '.'));
  if (amount == null || amount <= 0) return null;
  return (amount, match.group(2)!.toLowerCase());
}

Future<void> _exportMatvaretabellenReference() async {
  final uri = Uri.parse('https://www.matvaretabellen.no/api/nb/foods.json');
  stdout.writeln('Fetching Matvaretabellen: $uri');
  final response = await http.get(
    uri,
    headers: {
      'User-Agent': 'FoodSavrSharedCatalogSeed/0.1 (local; research)',
      'Accept': 'application/json',
    },
  );
  if (response.statusCode != 200) {
    stderr.writeln('Matvaretabellen HTTP ${response.statusCode}');
    return;
  }
  final out = Directory('build/catalogue_seed')..createSync(recursive: true);
  final file = File('${out.path}/matvaretabellen_foods_nb.json');
  await file.writeAsString(response.body);
  final decoded = jsonDecode(response.body);
  final n = decoded is List
      ? decoded.length
      : (decoded is Map ? decoded.length : 0);
  stdout.writeln(
    'Matvaretabellen: wrote $n top-level entries to ${file.path} '
    '(reference only — no GTIN upsert; credit Matvaretabellen / Mattilsynet)',
  );
}
