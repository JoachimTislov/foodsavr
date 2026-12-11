import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:receipt_recognition/receipt_recognition.dart';

import '../controllers/collection_preferences_controller.dart';
import '../domains/intake/api.dart';
import '../interfaces/i_receipt_repository.dart';
import '../models/product_model.dart';
import '../models/receipt_record.dart';
import 'collection_service.dart';
import 'ingestion_pipeline.dart';
import 'product_service.dart';
import 'receipt_barcode_mapping.dart';

/// Converts a recognized supermarket receipt into inventory products through
/// [IngestionPipeline].
///
/// Items land in a target inventory with an estimated expiry inferred by the
/// shared `core` pipeline, and each receipt is recorded so ingesting
/// it again adds nothing; lines withheld from an earlier ingest stay open. When a [CatalogProduct] catalog is supplied, only
/// [IngestionOutcome.accepted] items are written automatically; pending and
/// rejected items are returned on [ReceiptIngestionResult] for review (#193).
@lazySingleton
class ReceiptIngestionService {
  final ProductService _productService;
  final CollectionService _collectionService;
  final CollectionPreferencesController _preferences;
  final IReceiptRepository _receipts;
  final Logger _logger;
  final IngestionPipeline _pipeline;
  final IntakeReceiptLineTracker? _receiptLines;

  /// Product id kept when the catalogue write succeeded and the batch did not,
  /// so the next ingest of that line resumes the batch.
  final Map<String, String> _resumedProductIds = {};

  ReceiptIngestionService(
    this._productService,
    this._collectionService,
    this._preferences,
    this._receipts,
    this._logger, {
    IngestionPipeline? pipeline,
    IntakeReceiptLineTracker? receiptLines,
  }) : _pipeline = pipeline ?? IngestionPipeline(),
       _receiptLines = receiptLines;

  /// Adds recognized line items as products for [userId].
  /// Returns the created products (empty when the receipt was already
  /// added or when no items passed the confidence gate); throws when every
  /// write attempt fails.
  Future<List<Product>> ingestReceipt(
    RecognizedReceipt receipt,
    String userId, {
    String? collectionId,
    Iterable<CatalogProduct>? catalog,
  }) async {
    final result = await ingestReceiptDetailed(
      receipt,
      userId,
      collectionId: collectionId,
      catalog: catalog,
    );
    if (result.alreadyAdded) return const [];
    if (result.savedProducts.isEmpty && result.failedItems > 0) {
      throw StateError(
        'Failed to save all ${receipt.positions.length} receipt items',
      );
    }
    if (result.failedItems > 0) {
      _logger.w(
        'Partial ingestion: saved ${result.savedProducts.length}, '
        'failed ${result.failedItems} receipt items',
      );
    }
    return result.savedProducts;
  }

  /// Evaluates every non-excluded receipt line through [IngestionPipeline],
  /// writes accepted products into [collectionId] (or the user's default
  /// inventory when null), and reports saved, failed, pending, and rejected
  /// items.
  ///
  /// A receipt already ingested by [userId] adds nothing and reports
  /// [ReceiptIngestionResult.alreadyAdded]. [excluded] items are skipped;
  /// the receipt is still identified by everything on it.
  ///
  /// When [catalog] is supplied, only [IngestionOutcome.accepted] items are
  /// written automatically; [ReceiptIngestionResult.pendingItems] and
  /// [ReceiptIngestionResult.rejectedItems] remain untouched for confirmation
  /// (#193). When [catalog] is null, every valid line still flows through
  /// [IngestionPipeline] for normalization and shelf-life inference and is
  /// written for backward compatibility.
  ///
  /// [lineOverrides] carries the user's decision per receipt line index
  /// (#739): a [PendingLineOverride.targetProductId] adds the line's stock to
  /// that existing product through [ProductService.addExpiry] instead of
  /// creating a duplicate under the printed name, and a
  /// [PendingLineOverride.quantity] replaces the count the line is added
  /// with. Lines without an entry are written as before. An overridden line
  /// is recorded as saved, but its target is never listed among the record's
  /// product ids, which the activity feed's revert deletes; reverting stock
  /// added to a pre-existing product is deferred to the #713 ADR.
  ///
  /// Progress is kept per line: while a valid line is withheld (pending, low
  /// confidence, or a failed write), the saved lines are recorded as a part
  /// of the receipt instead of the whole receipt, so a later call (with a
  /// catalog that accepts them, or without one to confirm them) writes only
  /// the withheld lines. The call that leaves nothing outstanding records
  /// the receipt, and later calls report [ReceiptIngestionResult.alreadyAdded].
  /// That includes a call that writes nothing because the user excluded
  /// every remaining line, so a rescan offers those lines no more.
  ///
  /// Calls for the same receipt and user run one after another within this
  /// process, so a double submit writes the receipt once (#731).
  Future<ReceiptIngestionResult> ingestReceiptDetailed(
    RecognizedReceipt receipt,
    String userId, {
    String? collectionId,
    Set<RecognizedPosition> excluded = const {},
    Iterable<CatalogProduct>? catalog,
    Map<int, PendingLineOverride>? lineOverrides,
  }) {
    final receiptId = ReceiptRecord.idFor(receipt);
    return _serialized(
      '$userId/$receiptId',
      () => _ingest(
        receipt,
        receiptId,
        userId,
        collectionId: collectionId,
        excluded: excluded,
        catalog: catalog,
        lineOverrides: lineOverrides,
      ),
    );
  }

  /// Tails of the running ingests, keyed by user and receipt id.
  final Map<String, Future<void>> _running = {};

  /// Runs [ingest] after every earlier call with the same [key] has
  /// finished, whether it succeeded or failed.
  Future<T> _serialized<T>(String key, Future<T> Function() ingest) {
    final previous = _running[key] ?? Future<void>.value();
    final result = previous.then((_) => ingest());
    final tail = result.then<void>((_) {}, onError: (_) {});
    _running[key] = tail;
    tail.whenComplete(() {
      if (identical(_running[key], tail)) _running.remove(key);
    });
    return result;
  }

  Future<ReceiptIngestionResult> _ingest(
    RecognizedReceipt receipt,
    String receiptId,
    String userId, {
    String? collectionId,
    Set<RecognizedPosition> excluded = const {},
    Iterable<CatalogProduct>? catalog,
    Map<int, PendingLineOverride>? lineOverrides,
  }) async {
    if (await _receipts.exists(userId, receiptId)) {
      _logger.i('Receipt $receiptId was already added');
      return const ReceiptIngestionResult(
        savedProducts: [],
        failedItems: 0,
        alreadyAdded: true,
      );
    }
    final parts = await _receipts.partsOf(userId, receiptId);
    final savedLines = {for (final part in parts) ...part.lines};

    final target =
        collectionId ??
        await _preferences.resolveDefaultInventoryId(userId: userId);
    final now = DateTime.now();
    final purchased = receipt.purchaseDate?.value ?? now;
    final chain = receipt.store?.value;

    final inputs = <IngestionInput>[];
    final inputLines = <int>[];
    for (final (lineIndex, position) in receipt.positions.indexed) {
      if (excluded.contains(position) || savedLines.contains(lineIndex)) {
        continue;
      }
      final rawName = position.product.formattedValue.trim();
      String? rememberedBarcode;
      if (chain != null && rawName.isNotEmpty) {
        try {
          rememberedBarcode = await ReceiptBarcodeMapping().read(
            userId,
            chain,
            rawName,
          );
        } catch (error) {
          _logger.w('Receipt barcode mapping unavailable', error: error);
        }
      }
      // Only a recognized unit quantity is an explicit count; without one,
      // a count printed on the label (`2 STK MELK`) still applies. A user's
      // quantity decision (#739) replaces both.
      final overrideQuantity = lineOverrides?[lineIndex]?.quantity;
      final ocrQuantity = position.unit?.quantity.value;
      final sourceQuantity = switch (overrideQuantity) {
        final edited? => edited,
        null => ocrQuantity != null && ocrQuantity > 0 ? ocrQuantity : null,
      };
      inputLines.add(lineIndex);
      inputs.add(
        IngestionInput(
          id: '$receiptId:$lineIndex',
          rawName: rawName,
          source: IngestionSource.receipt,
          quantity: (overrideQuantity ?? _quantityFromPosition(position))
              .toDouble(),
          price: position.price.value.toDouble(),
          barcode: rememberedBarcode,
          purchasedAt: purchased,
          registeredAt: now,
          metadata: IngestionMetadata(
            sourceId: 'receipt',
            storeChain: chain,
            rawLineName: rawName.isEmpty ? null : rawName,
            externalTransactionId: receiptId,
            sourceQuantity: sourceQuantity,
          ),
        ),
      );
    }

    final gated = catalog != null;
    final batch = _pipeline.ingestBatch(inputs, catalog: catalog ?? const []);

    final saved = <Product>[];
    // Products this ingest created. A line applied to an existing product
    // (#739) adds stock to it, but never lists it here: the receipt record's
    // product ids feed the activity feed's revert, which deletes them.
    final createdIds = <String>[];
    final newLines = <int>[];
    final pending = <IngestedItem>[];
    final withheld = <IngestedItem>[];
    var failed = 0;
    var outstanding = 0;
    for (final (index, evaluated) in batch.items.indexed) {
      final shouldWrite = gated ? evaluated.isAccepted : !evaluated.isInvalid;
      if (!shouldWrite) {
        // Only items kept out of inventory are reported for review; a legacy
        // write keeps its decision in `evaluations` only.
        if (evaluated.isPending) pending.add(evaluated);
        if (evaluated.isRejected) withheld.add(evaluated);
        if (!evaluated.isInvalid) outstanding++;
        continue;
      }
      final lineIndex = inputLines[index];
      final targetProductId = lineOverrides?[lineIndex]?.targetProductId;
      try {
        final savedProduct = targetProductId == null
            ? await _saveDraft(
                _pipeline.toProduct(evaluated, userId: userId, now: now),
                resumeKey: evaluated.input.id,
              )
            : await _addToExistingProduct(
                targetProductId,
                evaluated,
                userId: userId,
                now: now,
              );
        saved.add(savedProduct);
        if (targetProductId == null) createdIds.add(savedProduct.id);
        newLines.add(lineIndex);
        // The saved product is an open receipt line of this session (S4):
        // the tracker holds what a later scan can match, never the product.
        final lineName =
            evaluated.input.metadata.rawLineName ??
            evaluated.input.rawName.trim();
        if (lineName.isNotEmpty) {
          _receiptLines?.track(
            productId: savedProduct.id,
            lineName: lineName,
            units: evaluated.inventoryQuantity,
            chain: evaluated.input.metadata.storeChain,
          );
        }
      } catch (e) {
        failed++;
        outstanding++;
        _logger.e(
          'Failed to add receipt line item "${evaluated.input.rawName}": $e',
        );
      }
    }

    // Leaving nothing outstanding after the user excluded the remaining
    // lines also finishes the receipt, though nothing new was written.
    final finished =
        outstanding == 0 && (excluded.isNotEmpty || savedLines.isNotEmpty);
    if (saved.isNotEmpty || finished) {
      if (createdIds.isNotEmpty) {
        if (target != null) {
          await _collectionService.addProductsToCollection(target, createdIds);
        } else {
          _logger.w(
            'No inventory to place ${createdIds.length} receipt items in',
          );
        }
      }
      final isPart = outstanding > 0;
      final recordProductIds = isPart
          ? createdIds
          : [
              ...{for (final part in parts) ...part.productIds, ...createdIds},
            ];
      final recordLines = isPart
          ? newLines
          : [
              ...{for (final part in parts) ...part.lines, ...newLines},
            ];
      await _record(
        userId,
        ReceiptRecord.from(
          receipt,
          productIds: recordProductIds,
          collectionId: target,
          now: now,
          lines: recordLines,
          part: isPart,
        ),
        // With nothing written, the record is the whole outcome: a failure
        // must reach the caller so the review stays for a retry.
        rethrowFailure: saved.isEmpty,
      );
    }
    _logger.i(
      'Ingested ${saved.length} products from receipt '
      '(${pending.length} pending, ${withheld.length} rejected)',
    );
    return ReceiptIngestionResult(
      savedProducts: saved,
      failedItems: failed,
      collectionId: target,
      // Every line was added before or excluded now.
      alreadyAdded: inputs.isEmpty && savedLines.isNotEmpty,
      evaluations: batch.items,
      pendingItems: pending,
      rejectedItems: withheld,
    );
  }

  /// Writes the idempotency record. A failure is logged, and thrown only
  /// with [rethrowFailure]: otherwise the products are already placed, so
  /// the ingest itself succeeded.
  Future<void> _record(
    String userId,
    ReceiptRecord record, {
    bool rethrowFailure = false,
  }) async {
    try {
      await _receipts.create(userId, record);
    } catch (e) {
      _logger.e('Failed to record receipt ${record.id}: $e');
      if (rethrowFailure) rethrow;
    }
  }

  int _quantityFromPosition(RecognizedPosition position) {
    final quantity = position.unit?.quantity.value;
    return quantity != null && quantity > 0 ? quantity : 1;
  }

  /// Saves the catalogue product, then its units as an inventory batch.
  ///
  /// [resumeKey] keeps the saved id when the batch write fails, so a retry
  /// adds the batch to that product instead of creating another one.
  Future<Product> _saveDraft(
    IngestedDraft draft, {
    required String resumeKey,
  }) async {
    final known = _resumedProductIds[resumeKey];
    final Product saved;
    if (known != null) {
      saved = draft.product.copyWith(id: known);
    } else {
      saved = await _productService.addProduct(draft.product);
      _resumedProductIds[resumeKey] = saved.id;
    }
    final batch = draft.batch;
    await _productService.addExpiry(
      saved.id,
      batch.expirationDate,
      quantity: batch.quantity,
      estimated: batch.estimated,
      unmatched: batch.unmatched,
      registeredAt: batch.registeredAt,
    );
    _resumedProductIds.remove(resumeKey);
    return saved;
  }

  /// Adds [evaluated]'s stock to the existing product [productId] instead of
  /// creating a duplicate under the receipt's printed name (#739): the
  /// expiry the line would get, with the line's count, lands on the target
  /// product through [ProductService.addExpiry]. Returns the updated
  /// product.
  Future<Product> _addToExistingProduct(
    String productId,
    IngestedItem evaluated, {
    required String userId,
    required DateTime now,
  }) async {
    final draft = _pipeline.toProduct(evaluated, userId: userId, now: now);
    final expiry = draft.batch;
    return _productService.addExpiry(
      productId,
      expiry.expirationDate,
      quantity: expiry.quantity,
      estimated: true,
      unmatched: true,
      registeredAt: expiry.registeredAt,
    );
  }
}

/// The user's decision for one withheld receipt line (#739).
class PendingLineOverride {
  const PendingLineOverride({this.targetProductId, this.quantity});

  /// Existing product the line's stock is added to instead of creating a
  /// new product under the printed line name; null keeps the default write.
  final String? targetProductId;

  /// Count the line is added with; null keeps the count the source implies.
  final int? quantity;

  @override
  bool operator ==(Object other) =>
      other is PendingLineOverride &&
      other.targetProductId == targetProductId &&
      other.quantity == quantity;

  @override
  int get hashCode => Object.hash(targetProductId, quantity);
}

/// Outcome of ingesting a receipt: which products were saved, how many line
/// items failed, where they were placed, whether the receipt had already been
/// added, and the pipeline evaluations (including pending and rejected items).
class ReceiptIngestionResult {
  const ReceiptIngestionResult({
    required this.savedProducts,
    required this.failedItems,
    this.collectionId,
    this.alreadyAdded = false,
    this.evaluations = const [],
    this.pendingItems = const [],
    this.rejectedItems = const [],
  });

  final List<Product> savedProducts;
  final int failedItems;

  /// Inventory the products were added to; null when none was available.
  final String? collectionId;

  /// True when this receipt was ingested before and nothing was added.
  final bool alreadyAdded;

  /// Every non-excluded receipt line evaluated by [IngestionPipeline], in
  /// receipt order.
  final List<IngestedItem> evaluations;

  /// Plausible matches kept out of inventory, awaiting user confirmation
  /// (#193). Empty without a catalog, where valid lines are written.
  final List<IngestedItem> pendingItems;

  /// Items kept out of inventory: invalid, or (with a catalog) held back
  /// below the confirmation threshold. Lines written by the legacy path keep
  /// their decision in [evaluations] only.
  final List<IngestedItem> rejectedItems;

  /// Whether any line item requires user confirmation before inventory write.
  bool get hasPendingConfirmation => pendingItems.isNotEmpty;
}
