/// The intake domain's public boundary (ADR 0013, #771).
///
/// Intake is the external boundary: camera OCR, loyalty and provider
/// adapters hand what came in to this API, the user reviews it within the
/// session, and the kept items become stock through [InventoryApi]. Nothing
/// external is persisted (D5): a review lives for the session only, and
/// preventing duplicates across rescans is a dedicated follow-up (#768).
library;

import '../../contracts/ids.dart';
import '../../contracts/product_snapshot.dart';
import '../../contracts/stock_outcome.dart';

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
  IntakeItem({required this.product, required this.quantity, this.keep = true});

  /// The product the item is applied to.
  final ProductSnapshot product;

  /// How many units the item adds to [product].
  final double quantity;

  /// Whether the next apply adds this item; false discards it.
  bool keep;

  @override
  bool operator ==(Object other) =>
      other is IntakeItem &&
      other.product == product &&
      other.quantity == quantity &&
      other.keep == keep;

  @override
  int get hashCode => Object.hash(runtimeType, product, quantity, keep);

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
  });

  /// A camera-OCR submit; [sourceId] keys the #731 serialization.
  const IntakeSubmission.camera({
    required this.ownerId,
    required this.sourceId,
    required this.items,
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
  IntakeReview(this.submission) : items = List.of(submission.items);

  /// The submit under review.
  final IntakeSubmission submission;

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
