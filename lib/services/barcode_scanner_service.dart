import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:core/core.dart' show Gs1Code;
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:injectable/injectable.dart';

import '../models/product_model.dart';
import '../utils/barcode_validator.dart';
import 'ingestion_pipeline.dart';
import 'open_food_facts_client.dart';
import 'product_service.dart';

/// Lookup callback returning Open Food Facts (or external catalog) metadata
/// for a normalized barcode, or null when no exact match exists.
typedef BarcodeLookup = Future<OffProductData?> Function(String barcode);

@injectable
class BarcodeScannerService {
  BarcodeScannerService({IngestionPipeline? pipeline, ProductService? products})
    : _pipeline = pipeline ?? IngestionPipeline(),
      _products = products;

  final IngestionPipeline _pipeline;
  final ProductService? _products;

  /// Product id kept when the catalogue write succeeded and the batch did not,
  /// so the next scan of that barcode resumes the batch.
  final Map<String, String> _resumedProductIds = {};

  static bool get supportsCameraScanning =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Whether browsers scan barcodes live, through the web scanner. Text
  /// recognition (expiry dates, receipts) has no web implementation.
  static bool get supportsWebScanning => kIsWeb;

  /// Whether a live barcode scanner exists on this platform.
  static bool get supportsLiveScanning =>
      supportsCameraScanning || supportsWebScanning;

  static Future<CameraDescription?> findCamera() async {
    if (!supportsCameraScanning) return null;

    final cameras = await availableCameras();
    return cameras
            .where((camera) => camera.lensDirection == CameraLensDirection.back)
            .firstOrNull ??
        cameras.firstOrNull;
  }

  static Future<bool>? _hasHardware;

  /// Whether a camera exists, detected once and cached until
  /// [refreshCameraDetection].
  static Future<bool> hasHardware() => _hasHardware ??= _detectHardware();

  static Future<bool> _detectHardware() async {
    try {
      return await findCamera() != null;
    } catch (_) {
      // A failed detection may succeed later; do not remember it.
      _hasHardware = null;
      return false;
    }
  }

  /// Detects the camera again on the next [hasHardware], for example on a retry.
  static void refreshCameraDetection() => _hasHardware = null;

  // The plugin's default mask includes EAN, UPC, Data Matrix and QR.
  // Its iOS implementation adds masks, so overlapping formats are unsafe.
  BarcodeScanner? _barcodeScanner;

  Future<List<Barcode>> processImage(InputImage inputImage) {
    final scanner = _barcodeScanner ??= BarcodeScanner();
    return scanner.processImage(inputImage);
  }

  Future<void> close() async {
    final scanner = _barcodeScanner;
    _barcodeScanner = null;
    if (scanner != null) {
      await scanner.close();
    }
  }

  /// Evaluates a scanned [rawBarcode] through [IngestionPipeline].
  ///
  /// - GS1 Data Matrix / GS1-128 payloads are parsed via [Gs1Code.parse] so
  ///   their GTIN is matched.
  /// - Invalid barcodes (per [BarcodeValidator]) with no [fallbackName] are
  ///   rejected with [IngestionRejectionReason.invalidInput].
  /// - Exact matches on barcode (from [exactMatch] or [catalog]) short-circuit
  ///   with confidence `1.0` ([IngestionOutcome.accepted]).
  /// - When no exact barcode match exists, the scan falls through to
  ///   [IngestionPipeline] for name-based matching using [fallbackName].
  IngestedItem evaluateBarcode(
    String rawBarcode, {
    Iterable<CatalogProduct> catalog = const [],
    CatalogProduct? exactMatch,
    String? fallbackName,
    double quantity = 1,
    DateTime? registeredAt,
    List<String> tags = const [],
    String? imageUrl,
    String? category,
  }) {
    final parsed = _parseBarcode(rawBarcode);
    final trimmedFallback = fallbackName?.trim() ?? '';
    final metadata = IngestionMetadata(
      sourceId: 'barcode',
      rawLineName: trimmedFallback.isNotEmpty
          ? trimmedFallback
          : parsed.normalized,
      sourceQuantity: quantity.isFinite && quantity > 0
          ? quantity.round()
          : null,
      tags: tags,
      imageUrl: imageUrl,
      category: category,
    );

    if (!parsed.isValid) {
      if (trimmedFallback.isEmpty) {
        return _pipeline.ingest(
          IngestionInput(
            id: rawBarcode.trim(),
            rawName: '',
            source: IngestionSource.barcode,
            quantity: quantity,
            registeredAt: registeredAt,
            metadata: metadata,
          ),
          catalog: catalog,
        );
      }
      return _pipeline.ingest(
        IngestionInput(
          id: rawBarcode.trim(),
          rawName: trimmedFallback,
          source: IngestionSource.barcode,
          quantity: quantity,
          registeredAt: registeredAt,
          metadata: metadata,
        ),
        catalog: catalog,
      );
    }

    return _pipeline.ingestBarcode(
      barcode: parsed.normalized!,
      fallbackName: trimmedFallback.isEmpty ? null : trimmedFallback,
      exactMatch: exactMatch,
      catalog: catalog,
      quantity: quantity,
      registeredAt: registeredAt,
      metadata: metadata,
    );
  }

  /// Runs a scanned [rawBarcode] through [IngestionPipeline], optionally
  /// resolving unknown barcodes via [lookupByBarcode] and persisting accepted
  /// results via [saveProduct].
  ///
  /// - Exact barcode matches in [catalog] or from [lookupByBarcode]
  ///   short-circuit at confidence `1.0` ([IngestionOutcome.accepted]).
  /// - Unmatched barcodes fall through to name-based matching via
  ///   [fallbackName]; only [IngestionOutcome.accepted] items invoke
  ///   [saveProduct]. Pending and rejected results stay out of inventory so
  ///   they can be reviewed (#193).
  /// - Passing [seenBarcodes] makes repeated scans idempotent. A barcode is
  ///   claimed just before an accepted write (so overlapping calls sharing
  ///   the set save it once) and released if the write fails, so failed
  ///   writes can be retried. Previews without [saveProduct] record nothing.
  /// - [tags] and [category] describe a product already known for the
  ///   barcode (for example the user's own); tags from [lookupByBarcode]
  ///   replace [tags] for shelf-life inference.
  Future<BarcodeIngestionResult> ingestBarcode(
    String rawBarcode, {
    required String userId,
    Iterable<CatalogProduct> catalog = const [],
    BarcodeLookup? lookupByBarcode,
    Future<Product> Function(Product product)? saveProduct,
    String? fallbackName,
    double quantity = 1,
    DateTime? now,
    Set<String>? seenBarcodes,
    List<String> tags = const [],
    String? category,
  }) async {
    final timestamp = now ?? DateTime.now();
    final parsed = _parseBarcode(rawBarcode);
    final trimmedFallback = fallbackName?.trim() ?? '';

    if (!parsed.isValid && trimmedFallback.isEmpty) {
      final rejected = evaluateBarcode(
        rawBarcode,
        catalog: catalog,
        quantity: quantity,
        registeredAt: timestamp,
      );
      return BarcodeIngestionResult(evaluated: rejected);
    }

    if (parsed.isValid &&
        (seenBarcodes?.contains(parsed.normalized) ?? false)) {
      final replayEval = evaluateBarcode(
        rawBarcode,
        catalog: catalog,
        fallbackName: fallbackName,
        quantity: quantity,
        registeredAt: timestamp,
      );
      return BarcodeIngestionResult(
        evaluated: replayEval,
        alreadyAdded: true,
        confirmedExpiry: parsed.printedExpiry,
      );
    }

    final catalogList = catalog is List<CatalogProduct>
        ? catalog
        : catalog.toList(growable: false);

    // Check exact barcode match against the supplied catalog first. Only when
    // the barcode itself is absent from the catalog do we consult external
    // lookup (e.g. Open Food Facts) before falling through to name matching.
    CatalogProduct? externalExactMatch;
    var knownTags = tags;
    String? externalImageUrl;

    if (parsed.isValid &&
        !_pipeline.hasBarcodeMatch(parsed.normalized!, catalogList) &&
        lookupByBarcode != null) {
      OffProductData? external;
      try {
        external = await lookupByBarcode(parsed.normalized!);
      } catch (_) {
        external = null;
      }
      if (external != null) {
        final externalName = external.name?.trim();
        final resolvedName = externalName != null && externalName.isNotEmpty
            ? externalName
            : (trimmedFallback.isNotEmpty
                  ? trimmedFallback
                  : parsed.normalized!);
        externalExactMatch = CatalogProduct(
          id: parsed.normalized!,
          name: resolvedName,
          barcode: parsed.normalized,
        );
        if (external.tags.isNotEmpty) knownTags = external.tags;
        externalImageUrl = external.imageUrl;
      }
    }

    final evaluated = evaluateBarcode(
      rawBarcode,
      catalog: catalogList,
      exactMatch: externalExactMatch,
      fallbackName: trimmedFallback.isEmpty ? null : trimmedFallback,
      quantity: quantity,
      registeredAt: timestamp,
      tags: knownTags,
      imageUrl: externalImageUrl,
      category: category,
    );

    if (!evaluated.isAccepted) {
      return BarcodeIngestionResult(
        evaluated: evaluated,
        confirmedExpiry: parsed.printedExpiry,
      );
    }

    final draft = _pipeline.toProduct(
      evaluated,
      userId: userId,
      now: timestamp,
      confirmedExpiry: parsed.printedExpiry,
    );
    final product = draft.product;

    // A preview writes nothing, so it must not advance the replay set.
    if (saveProduct == null) {
      return BarcodeIngestionResult(
        evaluated: evaluated,
        product: product,
        confirmedExpiry: parsed.printedExpiry,
      );
    }

    // Claim the barcode synchronously before the write so an overlapping
    // call sharing [seenBarcodes] cannot also save it; a failed write
    // releases the claim so the barcode stays retryable.
    final replayKey = parsed.isValid ? parsed.normalized! : null;
    if (replayKey != null && seenBarcodes != null) {
      if (!seenBarcodes.add(replayKey)) {
        return BarcodeIngestionResult(
          evaluated: evaluated,
          alreadyAdded: true,
          confirmedExpiry: parsed.printedExpiry,
        );
      }
    }

    try {
      final products = _products;
      final resumeKey = replayKey ?? rawBarcode;
      final resumedId = _resumedProductIds[resumeKey];
      final Product saved;
      if (resumedId != null) {
        saved = product.copyWith(id: resumedId);
      } else {
        saved = await saveProduct(product);
        if (products != null) _resumedProductIds[resumeKey] = saved.id;
      }
      if (products != null) {
        final batch = draft.batch;
        await products.addExpiry(
          saved.id,
          batch.expirationDate,
          quantity: batch.quantity,
          estimated: batch.estimated,
          unmatched: batch.unmatched,
          registeredAt: batch.registeredAt,
        );
        _resumedProductIds.remove(resumeKey);
      }
      return BarcodeIngestionResult(
        evaluated: evaluated,
        product: saved,
        savedProduct: saved,
        confirmedExpiry: parsed.printedExpiry,
      );
    } catch (error) {
      if (replayKey != null) seenBarcodes?.remove(replayKey);
      return BarcodeIngestionResult(
        evaluated: evaluated,
        product: product,
        writeFailed: true,
        error: error,
        confirmedExpiry: parsed.printedExpiry,
      );
    }
  }

  ({bool isValid, String? normalized, DateTime? printedExpiry}) _parseBarcode(
    String rawBarcode,
  ) {
    final trimmed = rawBarcode.trim();
    if (trimmed.isEmpty) {
      return (isValid: false, normalized: null, printedExpiry: null);
    }
    final gs1 = Gs1Code.parse(trimmed);
    final candidate = gs1?.barcode ?? trimmed;
    final check = BarcodeValidator.validate(candidate);
    final isValid = check.validity != BarcodeValidity.invalidFormat;
    return (
      isValid: isValid,
      normalized: isValid ? check.barcode : null,
      printedExpiry: gs1?.bestExpiry,
    );
  }
}

/// Outcome of ingesting a scanned barcode through [IngestionPipeline].
class BarcodeIngestionResult {
  const BarcodeIngestionResult({
    required this.evaluated,
    this.product,
    this.savedProduct,
    this.alreadyAdded = false,
    this.writeFailed = false,
    this.error,
    this.confirmedExpiry,
  });

  /// Pipeline evaluation containing normalized [LineItem], [MatchResult],
  /// [ConfidenceDecision], and [IngestionOutcome].
  final IngestedItem evaluated;

  /// Materialized product when [evaluated] was accepted; null otherwise.
  final Product? product;

  /// Persisted product when an inventory write callback succeeded.
  final Product? savedProduct;

  /// True when this barcode was already ingested in the active replay set.
  final bool alreadyAdded;

  /// True when the inventory write callback threw an error.
  final bool writeFailed;

  /// The write error when [writeFailed] is true.
  final Object? error;

  /// Printed expiry parsed from a GS1 payload, if present.
  final DateTime? confirmedExpiry;

  bool get needsConfirmation => evaluated.needsConfirmation;
}
