/// Shared (everyone) catalogue value types — GTIN-keyed facts, no prices.
///
/// The catalogue domain has two catalogues:
/// - **Personal** — owner-scoped entries (`CatalogueEntry` / `CatalogueApi`).
/// - **Shared** — GTIN-keyed facts for everyone (`SharedCatalogRecord` /
///   `SharedCatalogApi`), always with provenance.
///
/// Callers must not invent product data.
library;

/// A Global Trade Item Number (GTIN-8/12/13/14), digits only.
///
/// The canonical key of the shared catalog. Spaces and hyphens from
/// labels are stripped; non-digit or out-of-range lengths are rejected.
final class Gtin {
  Gtin(String raw) : value = _normalize(raw);

  /// Creates a GTIN from its JSON form, a plain digit string.
  factory Gtin.fromJson(String json) => Gtin(json);

  /// Digits only, length 8, 12, 13, or 14.
  final String value;

  static final _digits = RegExp(r'^[0-9]+$');

  static String _normalize(String raw) {
    final value = raw.replaceAll(RegExp(r'[\s\-]'), '');
    if (!_digits.hasMatch(value) ||
        !(value.length == 8 ||
            value.length == 12 ||
            value.length == 13 ||
            value.length == 14)) {
      throw FormatException('GTIN must be 8, 12, 13, or 14 digits', raw);
    }
    return value;
  }

  @override
  bool operator ==(Object other) => other is Gtin && other.value == value;

  @override
  int get hashCode => Object.hash(runtimeType, value);

  @override
  String toString() => 'Gtin($value)';

  String toJson() => value;
}

/// Where a shared-catalog fact came from, and how much to trust it.
///
/// Every shared record rides on this provenance. [sourceId] names a known
/// pipeline (for example `openfoodfacts`, `matvaretabellen`, `kassalapp`,
/// `crowd`, `fixture`). [confidence] is in `[0, 1]`.
final class SharedCatalogProvenance {
  const SharedCatalogProvenance({
    required this.sourceId,
    required this.confidence,
    this.sourceUrl,
    this.license,
    this.retrievedAt,
  });

  factory SharedCatalogProvenance.fromJson(Map<String, dynamic> json) {
    final confidence = (json['confidence'] as num).toDouble();
    if (confidence < 0 || confidence > 1) {
      throw FormatException(
        'confidence must be between 0 and 1',
        json['confidence'],
      );
    }
    final sourceId = (json['sourceId'] as String).trim();
    if (sourceId.isEmpty) {
      throw const FormatException('sourceId must not be blank');
    }
    return SharedCatalogProvenance(
      sourceId: sourceId,
      confidence: confidence,
      sourceUrl: json['sourceUrl'] as String?,
      license: json['license'] as String?,
      retrievedAt: json['retrievedAt'] == null
          ? null
          : DateTime.parse(json['retrievedAt'] as String),
    );
  }

  /// Stable id of the data pipeline or provider.
  final String sourceId;

  /// Trust in `[0, 1]` for the facts this provenance covers.
  final double confidence;

  /// Optional URL of the source record.
  final String? sourceUrl;

  /// Optional licence marker, for example `CC-BY-4.0` or `ODbL`.
  final String? license;

  /// When the fact was retrieved from the source.
  final DateTime? retrievedAt;

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'confidence': confidence,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
    if (license != null) 'license': license,
    if (retrievedAt != null)
      'retrievedAt': retrievedAt!.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is SharedCatalogProvenance &&
      other.sourceId == sourceId &&
      other.confidence == confidence &&
      other.sourceUrl == sourceUrl &&
      other.license == license &&
      other.retrievedAt?.toUtc() == retrievedAt?.toUtc();

  @override
  int get hashCode => Object.hash(
    runtimeType,
    sourceId,
    confidence,
    sourceUrl,
    license,
    retrievedAt?.toUtc(),
  );

  @override
  String toString() =>
      'SharedCatalogProvenance($sourceId, confidence: $confidence)';
}

/// One GTIN-keyed grocery product in the shared catalog.
///
/// No prices, promotions, or discounts. Brand, category, net content, and
/// unit are optional only when the source did not provide them — never filled
/// in by guesswork.
final class SharedCatalogRecord {
  const SharedCatalogRecord({
    required this.gtin,
    required this.name,
    required this.provenance,
    this.brand,
    this.category,
    this.netContent,
    this.unit,
  });

  factory SharedCatalogRecord.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] as String).trim();
    if (name.isEmpty) {
      throw const FormatException('name must not be blank');
    }
    final netContent = json['netContent'] == null
        ? null
        : (json['netContent'] as num).toDouble();
    if (netContent != null && netContent <= 0) {
      throw FormatException('netContent must be positive', json['netContent']);
    }
    return SharedCatalogRecord(
      gtin: Gtin.fromJson(json['gtin'] as String),
      name: name,
      brand: _optionalTrim(json['brand'] as String?),
      category: _optionalTrim(json['category'] as String?),
      netContent: netContent,
      unit: _optionalTrim(json['unit'] as String?),
      provenance: SharedCatalogProvenance.fromJson(
        json['provenance'] as Map<String, dynamic>,
      ),
    );
  }

  final Gtin gtin;

  /// Product name as reported by the source, never blank.
  final String name;

  final String? brand;
  final String? category;

  /// Numeric net content when the source reported one (for example `500`).
  final double? netContent;

  /// Unit for [netContent], for example `g`, `ml`, or `pcs`.
  final String? unit;

  /// Mandatory source + confidence for every stored fact set.
  final SharedCatalogProvenance provenance;

  Map<String, dynamic> toJson() => {
    'gtin': gtin.toJson(),
    'name': name,
    if (brand != null) 'brand': brand,
    if (category != null) 'category': category,
    if (netContent != null) 'netContent': netContent,
    if (unit != null) 'unit': unit,
    'provenance': provenance.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is SharedCatalogRecord &&
      other.gtin == gtin &&
      other.name == name &&
      other.brand == brand &&
      other.category == category &&
      other.netContent == netContent &&
      other.unit == unit &&
      other.provenance == provenance;

  @override
  int get hashCode => Object.hash(
    runtimeType,
    gtin,
    name,
    brand,
    category,
    netContent,
    unit,
    provenance,
  );

  @override
  String toString() => 'SharedCatalogRecord(${gtin.value}, $name)';

  static String? _optionalTrim(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}
