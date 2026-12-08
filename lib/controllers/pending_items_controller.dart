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
/// whether the user keeps it, and whether it goes to the suggested product.
class PendingItem {
  PendingItem(this.evaluated, this.line);

  /// The pipeline result: source, raw line, match, confidence and shelf life.
  final IngestedItem evaluated;

  /// Index of the line on the receipt.
  final int line;

  /// Whether the next save adds this line; false discards it.
  bool get keep => _keep;
  bool _keep = true;

  /// True when the line matched one of the user's products plausibly; false
  /// when no product came close enough to suggest.
  bool get hasSuggestion => evaluated.isPending && evaluated.match.hasMatch;

  /// Whether a kept line adds its count to the suggested product; false
  /// adds it as a product under the printed name. Defaults to
  /// [hasSuggestion].
  bool get useSuggestion => _useSuggestion;
  late bool _useSuggestion = hasSuggestion;

  /// Id of the product a kept line adds stock to; null adds it as printed.
  String? get targetProductId =>
      useSuggestion ? evaluated.match.product?.id : null;
}

/// Outcome of the last [PendingItemsController.save] of a review.
enum PendingSaveStatus { idle, saving, failed }

/// The withheld lines of one scanned receipt, kept until the user adds or
/// discards them.
class PendingReview {
  PendingReview._({
    required this.id,
    required this.userId,
    required this.receipt,
    required this.collectionId,
    required this.excluded,
    required this.items,
    required this.onSaved,
  });

  /// The receipt id ([ReceiptRecord.idFor]).
  final String id;
  final String userId;
  final RecognizedReceipt receipt;

  /// Inventory the receipt was added to; null picks the default inventory.
  final String? collectionId;

  /// Positions the user left out before adding the receipt.
  final Set<RecognizedPosition> excluded;

  /// The lines awaiting a decision, in receipt order.
  final List<PendingItem> items;

  /// Receives the products a save added.
  final ValueChanged<List<Product>>? onSaved;

  PendingSaveStatus get status => _status;
  PendingSaveStatus _status = PendingSaveStatus.idle;

  /// Lines the last save could not write; 0 when it failed as a whole.
  int get failedItems => _failedItems;
  int _failedItems = 0;

  String? get storeChain => receipt.store?.value;
  DateTime? get purchasedAt => receipt.purchaseDate?.value;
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
/// kept lines once through [ReceiptIngestionService.ingestReceiptDetailed]: a
/// line with an accepted suggestion adds stock to that product, the others
/// are added as printed. The service records progress per line: a failed
/// write leaves the unsaved lines in the review, a retry writes only those,
/// and leaving the review keeps it here for later. A save that discards
/// every line still records the receipt, so a rescan holds nothing again.
@lazySingleton
class PendingItemsController extends ChangeNotifier {
  PendingItemsController(
    this._ingestion,
    this._products,
    this._receipts,
    this._logger,
  );

  final ReceiptIngestionService _ingestion;
  final ProductService _products;
  final IReceiptRepository _receipts;
  final Logger _logger;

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

  /// Keeps or discards [item] on the next save.
  void setKeep(PendingReview review, PendingItem item, bool keep) {
    if (review.status == PendingSaveStatus.saving || item.keep == keep) return;
    item._keep = keep;
    notifyListeners();
  }

  /// Adds [item] to its suggested product when [use], or as printed. Lines
  /// without a suggestion are always added as printed.
  void setUseSuggestion(PendingReview review, PendingItem item, bool use) {
    if (review.status == PendingSaveStatus.saving ||
        !item.hasSuggestion ||
        item.useSuggestion == use) {
      return;
    }
    item._useSuggestion = use;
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
      final result = await _ingestion.ingestReceiptDetailed(
        review.receipt,
        review.userId,
        collectionId: review.collectionId,
        excluded: {
          ...review.excluded,
          for (final item in review.items)
            if (!item.keep) review.receipt.positions[item.line],
        },
        matches: {
          for (final item in review.items)
            if (item.keep) item.line: ?item.targetProductId,
        },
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
    } catch (error) {
      _logger.e('Failed to save reviewed receipt items', error: error);
      review._status = PendingSaveStatus.failed;
      notifyListeners();
      return (saved: const <Product>[], done: false);
    }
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
