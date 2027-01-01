import 'package:flutter/foundation.dart' show immutable;
import 'package:core/core.dart' as core;
import 'package:core/core.dart'
    show
        CatalogProduct,
        ConfidenceDecision,
        FoodCategory,
        IngestionSource,
        LineItem,
        LineItemUnit,
        MatchResult;
import 'package:injectable/injectable.dart';

import '../domains/intake/api.dart';
import '../models/product_model.dart';
import '../models/expiry_entry.dart';

export 'package:core/core.dart'
    show
        CatalogProduct,
        ConfidenceDecision,
        ConfidenceGate,
        FoodCategory,
        FuzzyMatcher,
        IngestionSource,
        LineItem,
        LineItemUnit,
        MatchResult,
        Normalizer,
        PipelineResult,
        ShelfLifeInferer;

/// High-level disposition of an ingested item after running [IngestionPipeline].
enum IngestionOutcome {
  /// High confidence: safe to write to inventory automatically.
  accepted,

  /// Plausible match below the auto-add threshold: queue for user confirmation
  /// (#193) before writing to inventory.
  pending,

  /// Held out of inventory: either invalid input or confidence too weak to
  /// suggest automatically.
  rejected,
}

/// Why an item was assigned [IngestionOutcome.rejected].
enum IngestionRejectionReason {
  /// Missing usable name/barcode or non-positive quantity.
  invalidInput,

  /// Valid input whose catalog match fell below [ConfidenceGate.confirmThreshold].
  lowConfidence,
}

/// Source-specific context carried alongside a [LineItem] so downstream writes
/// and the pending-confirmation UI (#193) retain provenance.
@immutable
class IngestionMetadata {
  const IngestionMetadata({
    this.sourceId,
    this.storeChain,
    this.rawLineName,
    this.externalTransactionId,
    this.externalLineId,
    this.sourceQuantity,
    this.tags = const [],
    this.imageUrl,
    this.category,
  });

  /// Identifier of the source adapter or entry point (e.g. `receipt`, `rema`,
  /// `barcode`).
  final String? sourceId;

  /// Retail chain name when known (e.g. `Rema 1000`).
  final String? storeChain;

  /// Original unprocessed label as printed on a receipt or returned by a store.
  final String? rawLineName;

  /// External receipt or transaction id used for deduplication/provenance.
  final String? externalTransactionId;

  /// External line/product code reported by a loyalty API.
  final String? externalLineId;

  /// Discrete item count reported by the source before name-embedded
  /// weight/volume extraction (e.g. 2 cartons of "Lettmelk 1L").
  final int? sourceQuantity;

  /// External classification tags (e.g. Open Food Facts category tags).
  final List<String> tags;

  /// Product image URL when supplied by an external lookup.
  final String? imageUrl;

  /// Pre-assigned category key when supplied by an external lookup.
  final String? category;
}

/// Raw input from any ingestion entry point (receipt OCR, loyalty API,
/// barcode scan, or free text) entering [IngestionPipeline].
@immutable
class IngestionInput {
  const IngestionInput({
    required this.id,
    required this.rawName,
    required this.source,
    this.quantity = 1,
    this.unit = LineItemUnit.piece,
    this.price,
    this.barcode,
    this.purchasedAt,
    this.registeredAt,
    this.metadata = const IngestionMetadata(),
  });

  final String id;
  final String rawName;
  final IngestionSource source;
  final double quantity;
  final LineItemUnit unit;
  final double? price;
  final String? barcode;
  final DateTime? purchasedAt;
  final DateTime? registeredAt;
  final IngestionMetadata metadata;
}

/// Result of evaluating one [IngestionInput] through [IngestionPipeline].
///
/// Always retains [input] (with source metadata and raw quantity), the
/// normalized [LineItem] (null only when [isInvalid]), the [MatchResult],
/// [ConfidenceDecision], [IngestionOutcome], and inferred shelf-life metadata.
@immutable
class IngestedItem {
  const IngestedItem({
    required this.input,
    required this.item,
    required this.match,
    required this.decision,
    required this.outcome,
    this.rejectionReason,
    this.shelfLifeDays,
    this.inferredCategory,
  });

  final IngestionInput input;

  /// Normalized [LineItem], or null when [input] was rejected as invalid.
  final LineItem? item;
  final MatchResult match;
  final ConfidenceDecision decision;
  final IngestionOutcome outcome;
  final IngestionRejectionReason? rejectionReason;
  final int? shelfLifeDays;
  final FoodCategory? inferredCategory;

  bool get isAccepted => outcome == IngestionOutcome.accepted;
  bool get isPending => outcome == IngestionOutcome.pending;
  bool get isRejected => outcome == IngestionOutcome.rejected;
  bool get isInvalid =>
      rejectionReason == IngestionRejectionReason.invalidInput;

  /// True when the item matched plausibly and awaits user confirmation (#193).
  bool get needsConfirmation => outcome == IngestionOutcome.pending;

  /// True for any valid item not auto-accepted (both `confirm` and `hold`),
  /// so a review UI (#193) can let the user confirm, remap, or discard it.
  bool get requiresReview => !isAccepted && !isInvalid;

  /// Discrete integer count suitable for [ExpiryEntry.quantity].
  ///
  /// Precedence, highest first:
  /// 1. [IngestionMetadata.sourceQuantity]: a count the source reported
  ///    explicitly (loyalty API pieces, OCR unit quantity, scan count).
  /// 2. A count prefix on the label (`2 STK TINE HELMELK 1L` -> 2,
  ///    `2x MELK` -> 2); a bare leading number (`7 UP`) is not a count.
  /// 3. For measured inputs (grams, liters), the normalized amount.
  /// 4. A trailing piece count (`TINE MELK 2 STK`, `TINE MELK x2` -> 2).
  /// 5. The input count, so a trailing size such as `500g` or `12 PK`
  ///    describes the item rather than the number bought.
  int get inventoryQuantity {
    final normalized = item;
    if (normalized == null) return 0;
    final source = input.metadata.sourceQuantity;
    if (source != null && source > 0) return source;
    final prefixCount = labelCountPrefix(input.rawName);
    if (prefixCount != null) return prefixCount;
    final double base;
    if (!_isDiscrete(input.unit)) {
      base = normalized.quantity;
    } else if (normalized.unit == LineItemUnit.piece) {
      base = normalized.quantity;
    } else {
      base = input.quantity;
    }
    final rounded = base.round();
    return rounded > 0 ? rounded : 1;
  }

  static bool _isDiscrete(LineItemUnit unit) =>
      unit == LineItemUnit.piece || unit == LineItemUnit.package;

  static final RegExp _measuredPrefix = RegExp(
    r'^\d+(?:[.,]\d+)?\s*(?:ml|ltr|liter|l|kg|gram|g)\b',
    caseSensitive: false,
  );
  static final RegExp _countPrefix = RegExp(
    r'^(\d+)\s*(?:stykk|stk|pcs|pc|ea|pakke|pack|pkk|pk)\b',
    caseSensitive: false,
  );
  static final RegExp _multiplierPrefix = RegExp(
    r'^(\d+)\s*[x\u00d7]\s+(?=\S)',
    caseSensitive: false,
  );

  /// The item count printed before the name (`2 STK MELK`, `2x MELK`), or
  /// null when the label starts with a weight/volume or carries no explicit
  /// count token. A bare leading number (`7 UP`) is part of the name.
  static int? labelCountPrefix(String rawName) {
    final text = rawName.trim();
    if (_measuredPrefix.hasMatch(text)) return null;
    final match =
        _countPrefix.firstMatch(text) ?? _multiplierPrefix.firstMatch(text);
    return match == null ? null : int.tryParse(match.group(1)!);
  }
}

/// Aggregated output of running a batch of [IngestionInput]s through
/// [IngestionPipeline], preserving input order.
@immutable
class IngestionBatchResult {
  const IngestionBatchResult(this.items);

  final List<IngestedItem> items;

  List<IngestedItem> get accepted =>
      items.where((entry) => entry.isAccepted).toList(growable: false);

  List<IngestedItem> get pending =>
      items.where((entry) => entry.isPending).toList(growable: false);

  List<IngestedItem> get rejected =>
      items.where((entry) => entry.isRejected).toList(growable: false);

  List<IngestedItem> get invalid =>
      items.where((entry) => entry.isInvalid).toList(growable: false);

  List<IngestedItem> get reviewRequired =>
      items.where((entry) => entry.requiresReview).toList(growable: false);

  bool get hasPending => pending.isNotEmpty;
}

/// Resolves a stored or externally supplied category key to [FoodCategory],
/// the one taxonomy behind the `category` field.
///
/// [IngestionPipeline] is the single writer of that field (see [toProduct]);
/// every reader resolves keys through this function instead of keeping a
/// second list of category strings. [FoodCategory] names match directly;
/// anything else goes through the same keyword rules the writer applies to
/// names, so alias keys (`bread`) and legacy keys (`fruits`) land on the
/// category the product itself would infer.
FoodCategory? foodCategoryFromKey(String? key) {
  final normalized = key?.trim().toLowerCase();
  if (normalized == null || normalized.isEmpty) return null;
  for (final category in FoodCategory.values) {
    if (category.name == normalized) return category;
  }
  return core.ShelfLifeInferer().categorize(normalized);
}

/// App-level unified ingestion pipeline backed by `core`.
///
/// Gives receipt OCR, loyalty API imports (e.g. Rema), and barcode scans one
/// normalization, matching, shelf-life inference, and confidence contract.
@lazySingleton
class IngestionPipeline {
  IngestionPipeline()
    : _core = core.IngestionPipeline(),
      _normalizer = core.Normalizer(),
      _shelfLife = core.ShelfLifeInferer();

  /// Creates a pipeline with custom `core` components (for tests or
  /// custom confidence thresholds).
  IngestionPipeline.withComponents({
    core.Normalizer? normalizer,
    core.FuzzyMatcher? matcher,
    core.ShelfLifeInferer? shelfLife,
    core.ConfidenceGate? gate,
  }) : _core = core.IngestionPipeline(
         normalizer: normalizer,
         matcher: matcher,
         shelfLife: shelfLife,
         gate: gate,
       ),
       _normalizer = normalizer ?? core.Normalizer(),
       _shelfLife = shelfLife ?? core.ShelfLifeInferer();

  final core.IngestionPipeline _core;
  final core.Normalizer _normalizer;
  final core.ShelfLifeInferer _shelfLife;

  static final RegExp _digitsOnly = RegExp(r'^[0-9]+$');
  static final RegExp _hasAlphanumeric = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// Evaluates a single [input] against [catalog].
  IngestedItem ingest(
    IngestionInput input, {
    Iterable<CatalogProduct> catalog = const [],
  }) {
    final trimmedName = input.rawName.trim();
    final trimmedBarcode = _normalizeOptionalBarcode(input.barcode);

    if (!input.quantity.isFinite ||
        input.quantity <= 0 ||
        (trimmedName.isEmpty && trimmedBarcode == null)) {
      return _invalidResult(input);
    }

    final catalogList = catalog is List<CatalogProduct>
        ? catalog
        : catalog.toList(growable: false);

    // Align barcodes that differ only by 13-digit zero-padding so core's
    // exact barcode matcher finds them reliably.
    final matchedCatalogBarcode = trimmedBarcode == null
        ? null
        : _findMatchingCatalogBarcode(trimmedBarcode, catalogList);

    final lineItem = LineItem(
      id: input.id,
      rawName: trimmedName,
      quantity: input.quantity,
      unit: input.unit,
      price: input.price,
      barcode: matchedCatalogBarcode ?? trimmedBarcode,
      source: input.source,
      purchasedAt: input.purchasedAt,
      registeredAt: input.registeredAt,
    );

    // The normalizer can replace the input quantity with one printed on the
    // label (`0 STK TINE HELMELK`), so validate the normalized values before
    // core builds a LineItem from them.
    final normalizedQuantity = _normalizer
        .normalize(
          trimmedName,
          fallbackQuantity: input.quantity,
          fallbackUnit: input.unit,
        )
        .quantity;
    if (!normalizedQuantity.isFinite ||
        normalizedQuantity <= 0 ||
        IngestedItem.labelCountPrefix(trimmedName) == 0) {
      return _invalidResult(input);
    }

    final result = _core.process(lineItem, catalogList);

    // Punctuation-only names without a barcode carry no letters or digits and
    // cannot represent a real food item.
    if (trimmedBarcode == null &&
        !_hasAlphanumeric.hasMatch(result.item.normalizedName)) {
      return _invalidResult(input);
    }

    final finalItem =
        matchedCatalogBarcode != null && matchedCatalogBarcode != trimmedBarcode
        ? result.item.copyWith(barcode: trimmedBarcode)
        : result.item;

    final matchedProduct = result.match.product;
    final matchedName = matchedProduct?.name.trim().toLowerCase() ?? '';
    // An exact barcode hit identifies the product, so its catalog name (not a
    // free-text fallback label) drives category and shelf-life inference.
    final barcodeMatched =
        trimmedBarcode != null &&
        matchedName.isNotEmpty &&
        matchedProduct?.barcode != null &&
        _sameBarcode(trimmedBarcode, matchedProduct!.barcode!.trim());
    final inferredCategory = barcodeMatched
        ? (_shelfLife.categorize(matchedName) ??
              _shelfLife.categorize(finalItem.normalizedName))
        : (_shelfLife.categorize(finalItem.normalizedName) ??
              (matchedName.isEmpty
                  ? null
                  : _shelfLife.categorize(matchedName)));
    final shelfLifeDays = _resolveShelfLifeDays(
      barcodeMatched
          ? (_shelfLife.estimate(normalizedName: matchedName)?.days ??
                result.shelfLifeDays)
          : result.shelfLifeDays,
      barcodeMatched ? matchedName : finalItem.normalizedName,
      matchedName,
      input.metadata,
    );
    final enrichedItem = shelfLifeDays != finalItem.inferredShelfLifeDays
        ? finalItem.copyWith(inferredShelfLifeDays: shelfLifeDays)
        : finalItem;

    final (outcome, reason) = switch (result.decision) {
      ConfidenceDecision.autoAdd => (IngestionOutcome.accepted, null),
      ConfidenceDecision.confirm => (IngestionOutcome.pending, null),
      ConfidenceDecision.hold => (
        IngestionOutcome.rejected,
        IngestionRejectionReason.lowConfidence,
      ),
    };

    return IngestedItem(
      input: input,
      item: enrichedItem,
      match: result.match,
      decision: result.decision,
      outcome: outcome,
      rejectionReason: reason,
      shelfLifeDays: shelfLifeDays,
      inferredCategory: inferredCategory,
    );
  }

  /// Evaluates every input in [inputs] against [catalog], preserving order.
  IngestionBatchResult ingestBatch(
    Iterable<IngestionInput> inputs, {
    Iterable<CatalogProduct> catalog = const [],
  }) {
    final catalogList = catalog is List<CatalogProduct>
        ? catalog
        : catalog.toList(growable: false);
    return IngestionBatchResult([
      for (final input in inputs) ingest(input, catalog: catalogList),
    ]);
  }

  /// Whether [catalog] contains a product matching [barcode] (exact or
  /// 13-digit zero-padded equality).
  bool hasBarcodeMatch(String barcode, Iterable<CatalogProduct> catalog) {
    final normalized = _normalizeOptionalBarcode(barcode);
    if (normalized == null) return false;
    final catalogList = catalog is List<CatalogProduct>
        ? catalog
        : catalog.toList(growable: false);
    return _findMatchingCatalogBarcode(normalized, catalogList) != null;
  }

  /// Evaluates a barcode scan through the unified pipeline.
  ///
  /// - If [exactMatch] is provided (e.g. from an exact Open Food Facts lookup)
  ///   or [catalog] contains a matching barcode, matching short-circuits at
  ///   confidence `1.0` ([IngestionOutcome.accepted]).
  /// - Otherwise, the scan falls through to name-based matching using
  ///   [fallbackName] against [catalog].
  IngestedItem ingestBarcode({
    required String barcode,
    String? fallbackName,
    CatalogProduct? exactMatch,
    Iterable<CatalogProduct> catalog = const [],
    double quantity = 1,
    DateTime? registeredAt,
    IngestionMetadata metadata = const IngestionMetadata(sourceId: 'barcode'),
  }) {
    final trimmedBarcode = _normalizeOptionalBarcode(barcode);
    final trimmedFallback = fallbackName?.trim() ?? '';

    final input = IngestionInput(
      id: trimmedBarcode ?? trimmedFallback,
      rawName: trimmedFallback.isNotEmpty
          ? trimmedFallback
          : (exactMatch?.name ?? ''),
      source: IngestionSource.barcode,
      quantity: quantity,
      barcode: trimmedBarcode,
      registeredAt: registeredAt,
      metadata: metadata,
    );

    if (!quantity.isFinite ||
        quantity <= 0 ||
        (trimmedBarcode == null && trimmedFallback.isEmpty)) {
      return _invalidResult(input);
    }

    if (exactMatch != null && trimmedBarcode != null) {
      final exactCandidate = CatalogProduct(
        id: exactMatch.id,
        name: exactMatch.name,
        barcode: exactMatch.barcode ?? trimmedBarcode,
        keywords: exactMatch.keywords,
      );
      return ingest(input, catalog: [exactCandidate, ...catalog]);
    }

    // No external exact match: evaluate against catalog. Exact barcode hit in
    // catalog short-circuits at 1.0 inside core.FuzzyMatcher; otherwise it
    // falls through to name-based matching on fallbackName.
    return ingest(input, catalog: catalog);
  }

  /// Converts a valid [evaluated] item into a catalog [Product] plus the
  /// inventory batch its quantity and expiry belong on.
  ///
  /// Throws [StateError] if [evaluated] was rejected as invalid (has no
  /// normalized [LineItem]). The product document carries no quantity.
  IngestedDraft toProduct(
    IngestedItem evaluated, {
    required String userId,
    required DateTime now,
    String id = '',
    DateTime? confirmedExpiry,
    bool? unmatched,
  }) {
    final lineItem = evaluated.item;
    if (lineItem == null) {
      throw StateError(
        'Cannot convert an invalid ingestion record (${evaluated.input.id}) '
        'into a Product',
      );
    }

    final metadata = evaluated.input.metadata;
    final matched = evaluated.match.hasMatch ? evaluated.match.product : null;
    final rawName = evaluated.input.rawName.trim();
    final productName = matched != null
        ? matched.name
        : (rawName.isNotEmpty
              ? rawName
              : (lineItem.barcode ?? lineItem.rawName));
    final registeredAt = lineItem.registeredAt ?? now;
    final expiryBase = lineItem.purchasedAt ?? registeredAt;
    final expirationDate =
        confirmedExpiry ??
        expiryBase.add(
          Duration(
            days:
                evaluated.shelfLifeDays ??
                _shelfLife.defaultFor(FoodCategory.other) ??
                core.ShelfLifeInferer.defaultDays[FoodCategory.other]!,
          ),
        );
    // Receipt identity stays off Product (S4 / D5). Unmatched is inventory
    // matching status: receipt and loyalty units wait for a barcode match.
    final unmatchedUnits =
        unmatched ??
        (evaluated.input.source == IngestionSource.receipt ||
            evaluated.input.source == IngestionSource.loyaltyApi);
    // The writer owns the category field, so it stores the one taxonomy's
    // key: an external metadata category is resolved through
    // [foodCategoryFromKey] and only passed through raw when the taxonomy
    // does not know it.
    final storedCategory =
        evaluated.inferredCategory ?? foodCategoryFromKey(metadata.category);
    return IngestedDraft(
      product: Product(
        id: id,
        name: productName,
        description: '',
        userId: userId,
        category: storedCategory?.name ?? metadata.category,
        imageUrl: metadata.imageUrl,
        barcode: lineItem.barcode ?? matched?.barcode,
        mappedFromProductId: matched?.id,
        tags: metadata.tags,
      ),
      batch: ExpiryEntry(
        quantity: evaluated.inventoryQuantity,
        estimated: confirmedExpiry == null,
        unmatched: unmatchedUnits,
        registeredAt: registeredAt,
        expirationDate: expirationDate,
      ),
    );
  }

  /// Adapts app [Product] models into `core` [CatalogProduct]s. A receipt
  /// line tracked for [receiptLines] (this session only) contributes its
  /// printed label as a keyword, so an OCR line can match the product its
  /// earlier purchase already matched.
  static List<CatalogProduct> catalogFromProducts(
    Iterable<Product> products, {
    IntakeReceiptLineTracker? receiptLines,
  }) {
    return [
      for (final product in products)
        CatalogProduct(
          id: product.id,
          name: product.name,
          barcode: _normalizeOptionalBarcode(product.barcode),
          keywords: [
            if (receiptLines?.entryFor(product.id) case final entry?
                when entry.lineName.trim().isNotEmpty &&
                    entry.lineName.trim().toLowerCase() !=
                        product.name.trim().toLowerCase())
              entry.lineName.trim(),
          ],
        ),
    ];
  }

  IngestedItem _invalidResult(IngestionInput input) => IngestedItem(
    input: input,
    item: null,
    match: const MatchResult.none(),
    decision: ConfidenceDecision.hold,
    outcome: IngestionOutcome.rejected,
    rejectionReason: IngestionRejectionReason.invalidInput,
  );

  int? _resolveShelfLifeDays(
    int? coreDays,
    String normalizedName,
    String matchedName,
    IngestionMetadata metadata,
  ) {
    if (metadata.tags.isNotEmpty || metadata.category != null) {
      final estimated = _shelfLife.estimate(
        tags: metadata.tags,
        category: metadata.category,
        normalizedName: normalizedName.isNotEmpty
            ? normalizedName
            : (matchedName.isEmpty ? null : matchedName),
      );
      if (estimated != null) return estimated.days;
    }
    if (coreDays != null) return coreDays;
    if (matchedName.isNotEmpty) {
      return _shelfLife.estimate(normalizedName: matchedName)?.days;
    }
    return null;
  }

  static String? _normalizeOptionalBarcode(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  static String? _findMatchingCatalogBarcode(
    String barcode,
    List<CatalogProduct> catalog,
  ) {
    for (final product in catalog) {
      final candidate = product.barcode?.trim();
      if (candidate == null || candidate.isEmpty) continue;
      if (_sameBarcode(barcode, candidate)) return product.barcode;
    }
    return null;
  }

  static bool _sameBarcode(String a, String b) {
    if (a == b) return true;
    if (_digitsOnly.hasMatch(a) &&
        _digitsOnly.hasMatch(b) &&
        a.length <= 13 &&
        b.length <= 13) {
      return a.padLeft(13, '0') == b.padLeft(13, '0');
    }
    return false;
  }
}

/// A catalog product and the inventory batch that holds its units.
///
/// The batch is not written onto the product document.
class IngestedDraft {
  const IngestedDraft({required this.product, required this.batch});

  final Product product;
  final ExpiryEntry batch;
}
