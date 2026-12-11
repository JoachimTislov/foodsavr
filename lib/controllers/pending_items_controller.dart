import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:receipt_recognition/receipt_recognition.dart';

import '../interfaces/i_receipt_repository.dart';
import '../models/product_model.dart';
import '../models/receipt_record.dart';
import '../services/ingestion_pipeline.dart';
import '../services/product_service.dart';
import '../services/receipt_ingestion_service.dart';

/// One withheld receipt line in a [PendingReview]: the pipeline's evaluation,
/// the user's target and count decisions, and whether the user keeps it.
class PendingItem {
  PendingItem(this.evaluated, this.line)
    : _quantity = evaluated.inventoryQuantity > 0
          ? evaluated.inventoryQuantity
          : 1;

  /// The pipeline result: source, raw line, match, confidence and shelf life.
  final IngestedItem evaluated;

  /// Index of the line on the receipt, or of the line within its review.
  final int line;

  /// Whether the next save adds this line; false discards it.
  bool get keep => _keep;
  bool _keep = true;

  /// True when the line matched one of the user's products plausibly; false
  /// when no product came close enough to suggest.
  bool get hasSuggestion => evaluated.isPending && evaluated.match.hasMatch;

  /// The suggested product's id, when the pipeline matched one plausibly.
  String? get suggestedProductId =>
      hasSuggestion ? evaluated.match.product!.id : null;

  /// The product the next save adds this line's stock to: the picked
  /// catalog product, the suggested match by default, or null to create a
  /// new product under the printed line name (#739).
  String? get targetProductId =>
      _createNew ? null : (_pickedProductId ?? suggestedProductId);

  /// The count the next save adds this line with, at least 1 (#739).
  int get quantity => _quantity;

  /// The catalog product the user picked for this line.
  String? _pickedProductId;

  /// True once the user chose to create a new product over the suggestion.
  bool _createNew = false;

  /// Keeps [productId] after the catalogue write so a failed batch retry
  /// adds stock to that product instead of creating another one.
  void rememberCreated(String productId) {
    _createNew = false;
    _pickedProductId = productId;
  }

  int _quantity;
}

/// Outcome of the last [PendingItemsController.save] of a review.
enum PendingSaveStatus { idle, saving, failed }

/// Where a review's withheld lines came from.
enum PendingReviewSource {
  /// Lines a scanned receipt's ingest held back.
  receipt,

  /// Lines a loyalty import's [PendingItemsController.queueLoyaltyReview]
  /// held back.
  loyalty,
}

/// The withheld lines of one receipt or loyalty transaction, kept until the
/// user adds or discards them.
class PendingReview {
  PendingReview._({
    required this.id,
    required this.userId,
    required this.source,
    required this.storeChain,
    required this.purchasedAt,
    required this.collectionId,
    required this.excluded,
    required this.items,
    required this.onSaved,
    this.receipt,
  });

  /// The receipt id ([ReceiptRecord.idFor]), or the loyalty review key.
  final String id;
  final String userId;
  final PendingReviewSource source;

  /// The scanned receipt, when [source] is [PendingReviewSource.receipt].
  final RecognizedReceipt? receipt;

  /// Store chain the lines were bought at, when known.
  final String? storeChain;

  /// When the lines were bought, when known.
  final DateTime? purchasedAt;

  /// Inventory the receipt was added to; null picks the default inventory.
  final String? collectionId;

  /// Positions the user left out before adding the receipt.
  final Set<RecognizedPosition> excluded;

  /// The lines awaiting a decision, in source order.
  final List<PendingItem> items;

  /// Receives the products a save added.
  final ValueChanged<List<Product>>? onSaved;

  PendingSaveStatus get status => _status;
  PendingSaveStatus _status = PendingSaveStatus.idle;

  /// Lines the last save could not write; 0 when it failed as a whole.
  int get failedItems => _failedItems;
  int _failedItems = 0;

  int get keptCount => items.where((item) => item.keep).length;
}

/// Products a review save added, and whether the review is finished.
typedef PendingSaveResult = ({List<Product> saved, bool done});

/// A receipt ingest and the review of the lines it withheld, if any.
typedef ReceiptReviewResult = ({
  ReceiptIngestionResult result,
  PendingReview? review,
});

/// Holds receipt lines the ingestion pipeline kept out of inventory (pending
/// or low-confidence matches) until the user adds or discards them (#193).
///
/// A receipt is ingested against the user's products, so only accepted lines
/// are written; the rest form a [PendingReview]. Saving a review writes the
/// kept lines once through [ReceiptIngestionService], which records progress
/// per line: a failed write leaves the unsaved lines in the review, a retry
/// writes only those, and leaving the review keeps it here for later. A
/// save that discards every line still records the receipt, so a rescan
/// holds nothing again.
///
/// Each kept line confirms the product it adds stock to and the count it is
/// added with (#739): the suggested match is the default target, the user
/// can pick another product from their catalog or create a new product, and
/// edit the count. Loyalty imports can queue their withheld lines for the
/// same review through [queueLoyaltyReview].
///
/// Reviews are session state in memory only (ADR 0013 D5: intake stores zero
/// persisted external receipt data). That scope is intentional: the review
/// holds raw external lines, which never reach storage; a save persists
/// only its outcome (products or a receipt record), and closing the app
/// drops the review as if the scan never happened.
@lazySingleton
class PendingItemsController extends ChangeNotifier {
  PendingItemsController(
    this._ingestion,
    this._products,
    this._receipts,
    this._logger, {
    IngestionPipeline? pipeline,
  }) : _pipeline = pipeline ?? IngestionPipeline();

  final ReceiptIngestionService _ingestion;
  final ProductService _products;
  final IReceiptRepository _receipts;
  final Logger _logger;
  final IngestionPipeline _pipeline;

  final List<PendingReview> _reviews = [];

  /// The reviews of [userId] awaiting a decision, oldest first.
  List<PendingReview> reviewsFor(String? userId) => [
    for (final review in _reviews)
      if (review.userId == userId) review,
  ];

  /// Number of lines awaiting review for [userId].
  int countFor(String? userId) =>
      reviewsFor(userId).fold(0, (sum, review) => sum + review.items.length);

  /// Ingests [receipt] against [userId]'s products and queues the lines the
  /// pipeline withheld; returns the service result and the new review.
  ///
  /// Without products to match against (none yet, or unreadable) every valid
  /// line is written, as before the confidence gate: no line could be told
  /// apart from another.
  Future<ReceiptReviewResult> ingestReceipt(
    RecognizedReceipt receipt,
    String userId, {
    String? collectionId,
    Set<RecognizedPosition> excluded = const {},
    ValueChanged<List<Product>>? onSaved,
  }) async {
    List<CatalogProduct>? catalog;
    try {
      final owned = await _products.getProducts(userId);
      if (owned.isNotEmpty) {
        catalog = IngestionPipeline.catalogFromProducts(owned);
      }
    } catch (error) {
      _logger.w(
        'Products unavailable; adding every receipt line',
        error: error,
      );
    }
    final result = await _ingestion.ingestReceiptDetailed(
      receipt,
      userId,
      collectionId: collectionId,
      excluded: excluded,
      catalog: catalog,
    );
    final items = [
      for (final evaluated in [...result.pendingItems, ...result.rejectedItems])
        if (evaluated.requiresReview)
          if (_lineOf(evaluated) case final line?) PendingItem(evaluated, line),
    ]..sort((a, b) => a.line.compareTo(b.line));
    final id = ReceiptRecord.idFor(receipt);
    _reviews.removeWhere((r) => r.id == id && r.userId == userId);
    final review = items.isEmpty
        ? null
        : PendingReview._(
            id: id,
            userId: userId,
            source: PendingReviewSource.receipt,
            storeChain: receipt.store?.value,
            purchasedAt: receipt.purchaseDate?.value,
            receipt: receipt,
            collectionId: result.collectionId ?? collectionId,
            excluded: excluded,
            items: items,
            onSaved: onSaved,
          );
    if (review != null) _reviews.add(review);
    notifyListeners();
    return (result: result, review: review);
  }

  /// Queues the lines a loyalty import (for example
  /// `ImportService.importTransactions`) withheld, so they can be confirmed
  /// through the same review as receipt lines (#739). One review is created
  /// per external transaction, grouped by the source and transaction id on
  /// the lines' metadata.
  ///
  /// Like every review, this is session state only (ADR 0013 D5): nothing is
  /// persisted until the user saves, and a save writes kept lines as
  /// products directly; the loyalty import's own replay history is not
  /// touched.
  void queueLoyaltyReview({
    required String userId,
    Iterable<IngestedItem> items = const [],
    ValueChanged<List<Product>>? onSaved,
  }) {
    final byTransaction = <String, List<IngestedItem>>{};
    for (final evaluated in items) {
      if (!evaluated.requiresReview) continue;
      final metadata = evaluated.input.metadata;
      final key = switch ((metadata.sourceId, metadata.externalTransactionId)) {
        (final source?, final transaction?) => '$source:$transaction',
        (final source?, _) => source,
        (_, final transaction?) => transaction,
        _ => 'loyalty',
      };
      (byTransaction[key] ??= []).add(evaluated);
    }
    for (final entry in byTransaction.entries) {
      final lines = entry.value;
      final id = 'loyalty:${entry.key}';
      _reviews.removeWhere((r) => r.id == id && r.userId == userId);
      _reviews.add(
        PendingReview._(
          id: id,
          userId: userId,
          source: PendingReviewSource.loyalty,
          storeChain: lines.first.input.metadata.storeChain,
          purchasedAt: lines
              .map((line) => line.input.purchasedAt ?? line.input.registeredAt)
              .nonNulls
              .firstOrNull,
          collectionId: null,
          excluded: const {},
          items: [
            for (final (line, evaluated) in lines.indexed)
              PendingItem(evaluated, line),
          ],
          onSaved: onSaved,
        ),
      );
    }
    if (byTransaction.isNotEmpty) notifyListeners();
  }

  /// Keeps or discards [item] on the next save.
  void setKeep(PendingReview review, PendingItem item, bool keep) {
    if (review.status == PendingSaveStatus.saving || item.keep == keep) return;
    item._keep = keep;
    notifyListeners();
  }

  /// Keeps or discards every line of [review].
  void setAll(PendingReview review, bool keep) {
    if (review.status == PendingSaveStatus.saving) return;
    for (final item in review.items) {
      item._keep = keep;
    }
    notifyListeners();
  }

  /// Sets the product the next save adds [item]'s stock to, or null to
  /// create a new product under the printed line name (#739). The suggested
  /// match stays the default until the user decides otherwise.
  void setTargetProduct(
    PendingReview review,
    PendingItem item,
    String? productId,
  ) {
    if (review.status == PendingSaveStatus.saving) return;
    final createsNew = productId == null;
    if (item._createNew == createsNew &&
        (createsNew || item._pickedProductId == productId)) {
      return;
    }
    item
      .._pickedProductId = createsNew ? null : productId
      .._createNew = createsNew;
    notifyListeners();
  }

  /// Sets how many the next save adds of [item]; bounded to at least 1
  /// (#739).
  void setQuantity(PendingReview review, PendingItem item, int quantity) {
    final bounded = quantity < 1 ? 1 : quantity;
    if (review.status == PendingSaveStatus.saving ||
        item._quantity == bounded) {
      return;
    }
    item._quantity = bounded;
    notifyListeners();
  }

  /// The user's decisions for [review]'s kept lines, keyed by receipt line
  /// (#739). Only lines whose target or count differs from what the
  /// pipeline evaluated are included, so a save without decisions reaches
  /// [ReceiptIngestionService] exactly as before.
  Map<int, PendingLineOverride> _overridesOf(PendingReview review) => {
    for (final item in review.items)
      if (item.keep)
        if (item.targetProductId != null ||
            item.quantity != item.evaluated.inventoryQuantity)
          item.line: PendingLineOverride(
            targetProductId: item.targetProductId,
            quantity: item.quantity == item.evaluated.inventoryQuantity
                ? null
                : item.quantity,
          ),
  };

  /// Writes the kept lines of [review] once and discards the rest.
  ///
  /// A complete save removes the review. When writes fail, the lines already
  /// saved leave the review and the rest stay with their decisions, so a
  /// retry writes only those.
  Future<PendingSaveResult> save(PendingReview review) async {
    if (review.status == PendingSaveStatus.saving ||
        !_reviews.contains(review)) {
      return (saved: const <Product>[], done: false);
    }
    review
      .._status = PendingSaveStatus.saving
      .._failedItems = 0;
    notifyListeners();
    try {
      return review.source == PendingReviewSource.loyalty
          ? await _saveLoyalty(review)
          : await _saveReceipt(review);
    } catch (error) {
      _logger.e('Failed to save reviewed receipt items', error: error);
      review._status = PendingSaveStatus.failed;
      notifyListeners();
      return (saved: const <Product>[], done: false);
    }
  }

  /// Writes the kept receipt lines of [review] through
  /// [ReceiptIngestionService] with the user's per-line decisions (#739).
  Future<PendingSaveResult> _saveReceipt(PendingReview review) async {
    final receipt = review.receipt;
    if (receipt == null) {
      return (saved: const <Product>[], done: false);
    }
    final overrides = _overridesOf(review);
    final result = await _saveLines(
      receipt,
      review,
      excluded: {
        ...review.excluded,
        for (final item in review.items)
          if (!item.keep) receipt.positions[item.line],
      },
      overrides: overrides,
    );
    if (result.savedProducts.isNotEmpty) {
      review.onSaved?.call(result.savedProducts);
    }
    if (result.failedItems > 0) {
      await _dropSavedLines(review);
      review
        .._status = PendingSaveStatus.failed
        .._failedItems = result.failedItems;
      notifyListeners();
      return (saved: result.savedProducts, done: false);
    }
    _reviews.remove(review);
    notifyListeners();
    return (saved: result.savedProducts, done: true);
  }

  /// Passes the receipt back through [ReceiptIngestionService], with the
  /// user's per-line decisions (#739). A save without decisions keeps the
  /// call identical to the ones before [lineOverrides] existed.
  Future<ReceiptIngestionResult> _saveLines(
    RecognizedReceipt receipt,
    PendingReview review, {
    required Set<RecognizedPosition> excluded,
    required Map<int, PendingLineOverride> overrides,
  }) {
    if (overrides.isEmpty) {
      return _ingestion.ingestReceiptDetailed(
        receipt,
        review.userId,
        collectionId: review.collectionId,
        excluded: excluded,
      );
    }
    return _ingestion.ingestReceiptDetailed(
      receipt,
      review.userId,
      collectionId: review.collectionId,
      excluded: excluded,
      lineOverrides: overrides,
    );
  }

  /// Writes the kept loyalty lines of [review] once each, as stock on the
  /// chosen product or as a new product (#739). The lines written leave the
  /// review, so a retry after a failed write adds only the rest.
  Future<PendingSaveResult> _saveLoyalty(PendingReview review) async {
    final saved = <Product>[];
    var failed = 0;
    for (final item in [...review.items]) {
      if (!item.keep) continue;
      try {
        saved.add(await _writeReviewedLine(review.userId, item));
        review.items.remove(item);
      } catch (error) {
        failed++;
        _logger.e(
          'Failed to save a reviewed loyalty line: '
          '${error.runtimeType}',
        );
      }
    }
    if (saved.isNotEmpty) review.onSaved?.call(saved);
    if (failed > 0) {
      review
        .._status = PendingSaveStatus.failed
        .._failedItems = failed;
      notifyListeners();
      return (saved: saved, done: false);
    }
    _reviews.remove(review);
    notifyListeners();
    return (saved: saved, done: true);
  }

  /// Writes one reviewed loyalty line: as stock on the product the user
  /// chose, or as a new product under the printed line name, with the
  /// count the user set (#739).
  Future<Product> _writeReviewedLine(String userId, PendingItem item) async {
    final evaluated = item.evaluated;
    final draft = _pipeline.toProduct(
      evaluated,
      userId: userId,
      now: DateTime.now(),
    );
    final quantity = item.quantity;
    final target = item.targetProductId;
    final expiry = draft.batch;
    if (target == null) {
      final saved = await _products.addProduct(draft.product);
      item.rememberCreated(saved.id);
      await _products.addExpiry(
        saved.id,
        expiry.expirationDate,
        quantity: quantity,
        estimated: expiry.estimated,
        unmatched: expiry.unmatched,
        registeredAt: expiry.registeredAt,
      );
      return saved;
    }
    return _products.addExpiry(
      target,
      expiry.expirationDate,
      quantity: quantity,
      estimated: true,
      unmatched: true,
      registeredAt: expiry.registeredAt,
    );
  }

  /// Removes the lines a partly failed save wrote. When the saved lines
  /// cannot be read, the review keeps them; the service skips them on retry
  /// as long as it recorded them.
  Future<void> _dropSavedLines(PendingReview review) async {
    try {
      final parts = await _receipts.partsOf(review.userId, review.id);
      final saved = {for (final part in parts) ...part.lines};
      review.items.removeWhere((item) => saved.contains(item.line));
    } catch (error) {
      _logger.w('Saved receipt lines unavailable', error: error);
    }
  }

  /// The receipt line of [evaluated], from the id `<receiptId>:<line>` that
  /// [ReceiptIngestionService] gives each receipt input.
  static int? _lineOf(IngestedItem evaluated) {
    final id = evaluated.input.id;
    return int.tryParse(id.substring(id.lastIndexOf(':') + 1));
  }
}
