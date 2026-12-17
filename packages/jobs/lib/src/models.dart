/// Fact row types written by job handlers into local SQL.
///
/// Aligned with `lib/contracts/shared_catalog*.dart` (`Gtin`,
/// `SharedCatalogProvenance`, `SharedCatalogRecord`) for later wiring into
/// `SharedCatalogApi`. Kept in-package so jobs stay pure Dart.
library;

/// A Global Trade Item Number (GTIN-8/12/13/14), digits only.
final class Gtin {
  Gtin(String raw) : value = _normalize(raw);

  factory Gtin.fromJson(String json) => Gtin(json);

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

/// Provenance required on every stored shared-catalog fact.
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

  final String sourceId;
  final double confidence;
  final String? sourceUrl;
  final String? license;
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
}

/// GTIN-keyed shared-catalog product fact (no prices).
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
  final String name;
  final String? brand;
  final String? category;
  final double? netContent;
  final String? unit;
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

  static String? _optionalTrim(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}

/// Observed discount / offer fact for one GTIN (never invented).
final class DiscountFact {
  const DiscountFact({
    required this.gtin,
    required this.storeId,
    required this.provenance,
    this.ownerId,
    this.period,
    this.offerLabel,
    this.priceOre,
    this.currency = 'NOK',
    this.validFrom,
    this.validTo,
  });

  final Gtin gtin;
  final String storeId;

  /// User the observation was fetched for (system-on-behalf-of-user).
  final String? ownerId;

  /// Period key used for this run (`weekly`, …).
  final String? period;

  final String? offerLabel;

  /// Integer øre when the source provided a price; never invented.
  final int? priceOre;
  final String currency;
  final DateTime? validFrom;
  final DateTime? validTo;
  final SharedCatalogProvenance provenance;
}
