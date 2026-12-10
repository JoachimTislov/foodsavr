/// The intake domain's public boundary (ADR 0013, #771).
///
/// Intake is the external boundary: camera OCR, loyalty and provider
/// adapters hand what came in to this API, the user reviews it within the
/// session, and the kept items become stock through [InventoryApi]. Nothing
/// external is persisted (D5): a review lives for the session only, and
/// preventing duplicates across rescans runs through the session-only
/// [SessionDuplicateGuard] over privacy-safe purchase fingerprints
/// (ADR 0014, #768).
library;

import '../../contracts/ids.dart';
import '../../contracts/product_snapshot.dart';
import '../../contracts/stock_outcome.dart';
import 'src/duplicate_detector.dart';

export 'src/duplicate_detector.dart';

/// How a submit arrived, which picks how its operation ids are generated.
enum IntakeChannel {
  /// Camera OCR: every pass gets a fresh id, because the same paper can be
  /// rescanned as a new submit.
  camera,

  /// A loyalty or provider source: ids derive deterministically from the
  /// external id, so re-ingesting the same external transaction applies
  /// once, whatever the session.
  external,
}

/// One item an external submit offered, already matched to a product
/// (#739), kept or discarded by the user for the next apply.
class IntakeItem {
  IntakeItem({
    required this.product,
    required this.quantity,
    this.keep = true,
    this.price,
  });

  /// The product the item is applied to.
  final ProductSnapshot product;

  /// How many units the item adds to [product].
  final double quantity;

  /// Whether the next apply adds this item; false discards it.
  bool keep;

  /// Optional unit price in major currency units, used to derive the purchase
  /// total for duplicate detection when the submission carries no explicit total.
  final double? price;

  @override
  bool operator ==(Object other) =>
      other is IntakeItem &&
      other.product == product &&
      other.quantity == quantity &&
      other.keep == keep &&
      other.price == price;

  @override
  int get hashCode => Object.hash(runtimeType, product, quantity, keep, price);

  @override
  String toString() => 'IntakeItem($product, $quantity, keep: $keep)';
}

/// One external submit up for review: its owner, the key that serializes
/// its ingests (#731), and the items it offered.
class IntakeSubmission {
  /// Builds a submit for [channel]; the [IntakeSubmission.camera] and
  /// [IntakeSubmission.external] constructors name the two real shapes.
  const IntakeSubmission({
    required this.ownerId,
    required this.sourceId,
    required this.channel,
    required this.items,
    this.externalId,
    this.storeChain,
    this.purchasedAt,
    this.totalCents,
  });

  /// A camera-OCR submit; [sourceId] keys the #731 serialization.
  const IntakeSubmission.camera({
    required this.ownerId,
    required this.sourceId,
    required this.items,
    this.storeChain,
    this.purchasedAt,
    this.totalCents,
  }) : channel = IntakeChannel.camera,
       externalId = null;

  /// A loyalty or provider submit; [externalId] derives the deterministic
  /// operation ids, so re-ingesting the same transaction applies once.
  const IntakeSubmission.external({
    required this.ownerId,
    required this.sourceId,
    // ignore: prefer_initializing_formals
    required String externalId,
    required this.items,
    this.storeChain,
    this.purchasedAt,
    this.totalCents,
  }) : channel = IntakeChannel.external,
       // ignore: prefer_initializing_formals
       externalId = externalId;

  final OwnerId ownerId;

  /// What the submit came from, for example the receipt id; ingests of the
  /// same owner and source run one at a time (#731).
  final String sourceId;

  final IntakeChannel channel;

  /// The source's own id of the transaction, for an external channel.
  final String? externalId;

  /// Optional store chain name used for privacy-safe duplicate fingerprinting.
  final String? storeChain;

  /// Optional purchase timestamp used for UTC day-bucket fingerprinting.
  final DateTime? purchasedAt;

  /// Optional purchase total in minor units (cents/øre) for fingerprinting.
  final int? totalCents;

  final List<IntakeItem> items;
}

/// One applied pass of a review: the operation that applied it and the
/// items it covered.
class IntakePass {
  IntakePass({required this.operationId, required this.itemIndexes});

  /// The operation that applied this pass; [InventoryApi.revertEffect] on it
  /// undoes the pass.
  final OperationId operationId;

  /// Indexes into [IntakeReview.items] of the items this pass applied.
  final Set<int> itemIndexes;

  /// Whether the pass was reverted since it was applied.
  bool get reverted => _reverted;
  bool _reverted = false;
}

/// A session-only review of one submit (#193): what is still pending, what
/// was applied in which pass, and what reverting restored to pending.
///
/// The state lives in this object, never in a store: when the session ends,
/// the review is gone, and a rescan starts a new one (#768). [IntakeApi]
/// drives the session mechanics; callers read the review and flip
/// [IntakeItem.keep].
class IntakeReview {
  /// Builds a review of [submission]; callers receive it from
  /// [IntakeApi.review] instead.
  IntakeReview(this.submission, {this.duplicateCheck})
    : items = List.of(submission.items);

  /// The submit under review.
  final IntakeSubmission submission;

  /// Duplicate-registration verdict computed when [IntakeApi.review] ran
  /// against [SessionDuplicateGuard] (ADR 0014, #768), or null when no
  /// guard was wired.
  final IntakeDuplicateCheck? duplicateCheck;

  /// The review's items, in submit order.
  final List<IntakeItem> items;

  /// The passes applied so far, oldest first.
  final List<IntakePass> passes = [];

  final Set<int> _applied = {};

  /// Indexes of the kept items the next pass can apply; [only] narrows the
  /// pass to those items, which is the multi-pass confirmation of #193.
  Set<int> pendingIndexes({Set<int>? only}) => {
    for (final (index, item) in items.indexed)
      if (item.keep &&
          !_applied.contains(index) &&
          (only == null || only.contains(index)))
        index,
  };

  /// The items waiting for a decision or a later apply.
  Iterable<IntakeItem> get pending sync* {
    for (final index in pendingIndexes()) {
      yield items[index];
    }
  }

  /// True while kept items still wait for an apply (#193 multi-pass); the
  /// review finishes once every kept item was applied or discarded.
  bool get isPart => pending.isNotEmpty;

  /// True when no kept item is waiting: the review is complete.
  bool get isComplete => !isPart;

  /// Records [pass] as the apply of its items.
  void applied(IntakePass pass) {
    passes.add(pass);
    _applied.addAll(pass.itemIndexes);
  }

  /// Marks [pass] reverted and returns its items to pending, so a later
  /// apply can add them again.
  void reverted(IntakePass pass) {
    pass._reverted = true;
    _applied.removeAll(pass.itemIndexes);
  }
}

/// What applying the kept items of a review produced.
class IntakeApply {
  const IntakeApply({
    required this.review,
    required this.pass,
    required this.outcome,
  });

  /// The review after the pass was applied.
  final IntakeReview review;

  /// The pass the apply created, named by its [IntakePass.operationId].
  final IntakePass pass;

  /// What the inventory domain answered.
  final StockOutcome outcome;
}

/// One receipt line still open for matching in this session: which product
/// it became, the chain and label it was bought under, and how many units
/// still wait for their barcode scan.
///
/// The state is session-only (D5): nothing here is persisted, and a line a
/// session never matched is gone when the session ends (#768).
final class IntakeReceiptLine {
  const IntakeReceiptLine({
    required this.productId,
    required this.lineName,
    required this.remainingUnits,
    this.chain,
  });

  /// The product the ingested line became.
  final String productId;

  /// The store chain shown on the receipt, when the source names one.
  final String? chain;

  /// The label as printed on the receipt.
  final String lineName;

  /// Units of the line not matched to a scan yet.
  final int remainingUnits;

  @override
  bool operator ==(Object other) =>
      other is IntakeReceiptLine &&
      other.productId == productId &&
      other.chain == chain &&
      other.lineName == lineName &&
      other.remainingUnits == remainingUnits;

  @override
  int get hashCode =>
      Object.hash(runtimeType, productId, chain, lineName, remainingUnits);

  @override
  String toString() =>
      'IntakeReceiptLine($productId, chain: $chain, $lineName, '
      'remaining: $remainingUnits)';
}

/// Tracks the receipt lines of the current session (S4): which ingested
/// products are still open, so a later barcode scan can match them, without
/// any of it reaching a stored product.
abstract interface class IntakeReceiptLineTracker {
  /// Records [units] units of the receipt line [lineName] bought at [chain]
  /// as [productId]. A repeated track of the same product replaces its
  /// entry.
  void track({
    required String productId,
    required String lineName,
    required int units,
    String? chain,
  });

  /// The open line recorded for [productId], or null when none is tracked.
  IntakeReceiptLine? entryFor(String productId);

  /// Units of [productId] still waiting for a scan; 0 when untracked or
  /// already fully matched.
  int openUnitsFor(String productId);

  /// Consumes [units] units of [productId]'s open line, down to 0: an
  /// exhausted line stops being tracked. Returns the entry as it was before
  /// the consume, so the caller can still read its [IntakeReceiptLine.chain]
  /// and [IntakeReceiptLine.lineName]; null when nothing is tracked.
  IntakeReceiptLine? consume(String productId, int units);

  /// Puts [units] unmatched units back on [productId]'s open line. A line
  /// this session exhausted is reopened with the chain and label last
  /// tracked for it; unknown products are ignored.
  void restore(String productId, int units);

  /// Drops every tracked line of the session.
  void clear();
}

/// Reviews external submits and turns their kept items into stock.
abstract class IntakeApi {
  /// Builds the session-only review of [submission].
  ///
  /// Nothing is persisted: no external payload is written anywhere, and a
  /// duplicate submit of the same source starts its own review (D5, #768).
  Future<IntakeReview> review(IntakeSubmission submission);

  /// Applies the kept, still pending items of [review] as one stock effect
  /// through [InventoryApi], under an explicit [IntakePass.operationId]:
  /// fresh per pass for camera OCR, deterministic for an external channel.
  ///
  /// With [only], the pass applies just those items, which is the multi-pass
  /// confirmation of #193: the rest stay pending for a later apply. When a
  /// review has more distinct products than one stock effect allows, the pass
  /// applies a bounded prefix and leaves the remaining kept items pending
  /// (`review.isPart == true`) for subsequent passes. Returns null when there
  /// is nothing to apply.
  Future<IntakeApply?> applyKept(IntakeReview review, {Set<int>? only});

  /// Reverts [pass] of [review] through [InventoryApi.revertEffect] and, when
  /// it was reverted, restores its items to pending for another apply.
  ///
  /// Partially consumed stock cannot be fully restored: the outcome's
  /// [RevertOutcome.shortfall] reports the unrestorable units (D6).
  Future<RevertOutcome> revertPass(IntakeReview review, IntakePass pass);
}

/// One purchased line as an external source reported it.
final class ExternalPurchaseLine {
  const ExternalPurchaseLine({
    required this.externalId,
    required this.name,
    this.quantity = 1,
    this.barcode,
    this.price,
    this.currency,
  });

  /// The source's own id of the product.
  final String externalId;

  /// The label the source prints for the product.
  final String name;

  /// How many units the line holds.
  final double quantity;

  /// The product's barcode, when the source reports one.
  final String? barcode;

  /// The price paid for one unit, in major units of [currency].
  final double? price;

  /// ISO 4217 code of [price].
  final String? currency;

  @override
  String toString() =>
      'ExternalPurchaseLine($externalId, $name, quantity: $quantity)';
}

/// One purchase as an external source reported it.
final class ExternalPurchaseTransaction {
  const ExternalPurchaseTransaction({
    required this.externalId,
    required this.chain,
    required this.lines,
    this.purchasedAt,
  });

  /// Stable across listings, so the same purchase ingests once whatever the
  /// session ([IntakeChannel.external]).
  final String externalId;

  /// The store chain the purchase was made at.
  final String chain;

  /// When the purchase happened, when the source reports it.
  final DateTime? purchasedAt;

  final List<ExternalPurchaseLine> lines;

  @override
  String toString() =>
      'ExternalPurchaseTransaction($externalId, $chain, ${lines.length} lines)';
}

/// The transactions one listing returned and where the next one continues.
final class ExternalPurchasePage {
  const ExternalPurchasePage(this.transactions, {this.nextCursor});

  final List<ExternalPurchaseTransaction> transactions;

  /// Passed as `since` to list the next page; null when there are no more.
  final String? nextCursor;
}

/// An external purchase source (loyalty API, receipt mailbox, ...) behind
/// one intake-owned interface. Sources plug in through
/// [ExternalSourceRegistry]; the domain never knows a provider list.
abstract interface class ExternalPurchaseSource {
  /// Unique among the registered sources; keys the deterministic external
  /// operation ids.
  String get id;

  /// The name shown to a user.
  String get displayName;

  /// Whether the source can list [ExternalPurchaseTransaction]s at all.
  bool get supportsPurchaseHistory;

  /// Lists the transactions after the cursor [since], or every transaction
  /// when it is null.
  ///
  /// Throws [ExternalSourceNotConnectedException] when the owner has not
  /// connected the source.
  Future<ExternalPurchasePage> listTransactions({String? since});
}

/// The owner has not connected [sourceId], or its grant is gone.
final class ExternalSourceNotConnectedException implements Exception {
  const ExternalSourceNotConnectedException(this.sourceId, [this.message]);

  /// The source that is not connected; identifies it without user data.
  final String sourceId;
  final String? message;

  @override
  String toString() => message == null
      ? 'ExternalSourceNotConnectedException($sourceId)'
      : 'ExternalSourceNotConnectedException($sourceId): $message';
}

/// Every registered [ExternalPurchaseSource], immutable and alphabetically
/// ordered by display name (then id), with no room for a duplicate id.
final class ExternalSourceRegistry {
  ExternalSourceRegistry(Iterable<ExternalPurchaseSource> sources) {
    final ordered = sources.toList()
      ..sort((a, b) {
        final byName = a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        );
        return byName == 0 ? a.id.compareTo(b.id) : byName;
      });
    final ids = <String>{};
    for (final source in ordered) {
      if (!ids.add(source.id)) {
        throw ArgumentError('Two sources for ${source.id}');
      }
    }
    this.sources = List.unmodifiable(ordered);
  }

  /// The registered sources, alphabetically by display name then id.
  late final List<ExternalPurchaseSource> sources;

  /// The source with [id], or null when none is registered.
  ExternalPurchaseSource? byId(String id) {
    for (final source in sources) {
      if (source.id == id) return source;
    }
    return null;
  }

  /// The sources that can list purchases, in registry order.
  Iterable<ExternalPurchaseSource> get withPurchaseHistory =>
      sources.where((source) => source.supportsPurchaseHistory);
}

/// What one intake sync produced: the reviews built per transaction, the
/// passes applied, and the sources it had to skip or give up on.
final class ExternalIntakeSyncResult {
  const ExternalIntakeSyncResult({
    required this.reviews,
    this.applied = const [],
    this.skippedSources = const [],
    this.failedSources = const [],
  });

  /// One review per listed transaction, in source order.
  final List<IntakeReview> reviews;

  /// The passes the sync applied, when it was asked to apply.
  final List<IntakeApply> applied;

  /// Sources skipped because the owner has not connected them.
  final List<String> skippedSources;

  /// Sources that failed with something other than a missing connection.
  final List<String> failedSources;
}

/// Pulls the purchase history of every connected external source through
/// [IntakeApi], statelessly: reviews (and optionally applies) each listed
/// transaction once, publishes what was observed, and writes nothing.
abstract interface class ExternalIntakeSync {
  /// Syncs the purchases of every connected source of the registry for
  /// [ownerId].
  ///
  /// Each transaction becomes an [IntakeSubmission.external] with a
  /// deterministic identity, so a replay of the same listing applies once
  /// whatever the session. With [apply], the kept items of every review are
  /// applied as stock; without it, the sync only reviews. Unconnected
  /// sources are skipped ([ExternalIntakeSyncResult.skippedSources]), a
  /// failing source never stops the rest, and no external payload is
  /// persisted anywhere (D5).
  Future<ExternalIntakeSyncResult> sync(OwnerId ownerId, {bool apply});
}
