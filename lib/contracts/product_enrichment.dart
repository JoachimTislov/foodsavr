/// Pure-Dart product enrichment contracts shared across lookup providers.
///
/// Carries shelf-life and storage-temperature hints keyed by GTIN without
/// coupling callers to a concrete backend or SDK (ADR 0013).
library;

/// Recommended storage temperature regime for a product.
enum StorageTemperatureHint { ambient, chilled, frozen }

/// Shelf-life and storage metadata hint for a product identified by [gtin].
final class ProductEnrichmentHint {
  const ProductEnrichmentHint({
    required this.gtin,
    this.shelfLifeDays,
    this.storageTemperature,
    this.minTempCelsius,
    this.maxTempCelsius,
    this.category,
    this.source = 'bff',
  });

  /// Parses canonical camelCase JSON while accepting snake_case equivalents.
  factory ProductEnrichmentHint.fromJson(Map<String, dynamic> json) {
    final gtin = _requireNonEmptyString(json['gtin'], 'gtin');
    final shelfLifeDays = _optionalPositiveInt(
      _pick(json, 'shelfLifeDays', 'shelf_life_days'),
      'shelfLifeDays',
    );
    final storageTemperature = _optionalTemperature(
      _pick(json, 'storageTemperature', 'storage_temperature'),
    );
    final minTempCelsius = _optionalDouble(
      _pick(json, 'minTempCelsius', 'min_temp_celsius'),
      'minTempCelsius',
    );
    final maxTempCelsius = _optionalDouble(
      _pick(json, 'maxTempCelsius', 'max_temp_celsius'),
      'maxTempCelsius',
    );
    final category = _optionalString(json['category'], 'category');
    final source = _optionalSource(json['source']);

    return ProductEnrichmentHint(
      gtin: gtin,
      shelfLifeDays: shelfLifeDays,
      storageTemperature: storageTemperature,
      minTempCelsius: minTempCelsius,
      maxTempCelsius: maxTempCelsius,
      category: category,
      source: source,
    );
  }

  final String gtin;
  final int? shelfLifeDays;
  final StorageTemperatureHint? storageTemperature;
  final double? minTempCelsius;
  final double? maxTempCelsius;
  final String? category;
  final String source;

  Map<String, dynamic> toJson() => {
    'gtin': gtin,
    if (shelfLifeDays != null) 'shelfLifeDays': shelfLifeDays,
    if (storageTemperature != null)
      'storageTemperature': storageTemperature!.name,
    if (minTempCelsius != null) 'minTempCelsius': minTempCelsius,
    if (maxTempCelsius != null) 'maxTempCelsius': maxTempCelsius,
    if (category != null) 'category': category,
    'source': source,
  };

  @override
  bool operator ==(Object other) =>
      other is ProductEnrichmentHint &&
      other.gtin == gtin &&
      other.shelfLifeDays == shelfLifeDays &&
      other.storageTemperature == storageTemperature &&
      other.minTempCelsius == minTempCelsius &&
      other.maxTempCelsius == maxTempCelsius &&
      other.category == category &&
      other.source == source;

  @override
  int get hashCode => Object.hash(
    runtimeType,
    gtin,
    shelfLifeDays,
    storageTemperature,
    minTempCelsius,
    maxTempCelsius,
    category,
    source,
  );

  @override
  String toString() =>
      'ProductEnrichmentHint(gtin: $gtin, shelfLifeDays: $shelfLifeDays, '
      'storageTemperature: ${storageTemperature?.name}, '
      'minTempCelsius: $minTempCelsius, maxTempCelsius: $maxTempCelsius, '
      'category: $category, source: $source)';
}

/// Pure-Dart boundary for looking up enrichment metadata for a GTIN.
abstract interface class ProductEnrichmentProvider {
  String get id;
  Future<ProductEnrichmentHint?> lookupGtin(String gtin);
}

Object? _pick(Map<String, dynamic> json, String camel, String snake) =>
    json.containsKey(camel) ? json[camel] : json[snake];

String _requireNonEmptyString(Object? raw, String field) {
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException(
      'ProductEnrichmentHint field "$field" must be a non-empty string',
    );
  }
  return raw;
}

String? _optionalString(Object? raw, String field) {
  if (raw == null) return null;
  if (raw is! String) {
    throw FormatException(
      'ProductEnrichmentHint field "$field" must be a string',
    );
  }
  return raw.trim().isEmpty ? null : raw;
}

String _optionalSource(Object? raw) {
  if (raw == null) return 'bff';
  if (raw is! String || raw.trim().isEmpty) {
    throw const FormatException(
      'ProductEnrichmentHint field "source" must be a non-empty string',
    );
  }
  return raw;
}

int? _optionalPositiveInt(Object? raw, String field) {
  if (raw == null) return null;
  if (raw is! int || raw <= 0) {
    throw FormatException(
      'ProductEnrichmentHint field "$field" must be a positive integer',
    );
  }
  return raw;
}

double? _optionalDouble(Object? raw, String field) {
  if (raw == null) return null;
  if (raw is! num || raw.isNaN || raw.isInfinite) {
    throw FormatException(
      'ProductEnrichmentHint field "$field" must be a finite number',
    );
  }
  return raw.toDouble();
}

StorageTemperatureHint? _optionalTemperature(Object? raw) {
  if (raw == null) return null;
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException('Invalid storageTemperature: $raw');
  }
  return switch (raw.trim().toLowerCase()) {
    'ambient' => StorageTemperatureHint.ambient,
    'chilled' => StorageTemperatureHint.chilled,
    'frozen' => StorageTemperatureHint.frozen,
    _ => throw FormatException('Unknown storageTemperature: $raw'),
  };
}
