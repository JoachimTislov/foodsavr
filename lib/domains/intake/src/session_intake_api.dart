import 'dart:convert';
import 'dart:math';

import 'package:core/core.dart';
import 'package:crypto/crypto.dart';
import 'package:injectable/injectable.dart';

import '../../../contracts/ids.dart';
import '../../../contracts/stock_command.dart';
import '../../../contracts/stock_line.dart';
import '../../../contracts/stock_outcome.dart';
import '../api.dart';
import '../../inventory/api.dart';

/// The stateless [IntakeApi] adapter: session-only review, stock through
/// [InventoryApi] (ADR 0013, #771).
///
/// The adapter holds no storage: a review lives in its [IntakeReview] object
/// for the session, and the only writes are the stock effects it asks the
/// inventory domain for. Per-submit operation ids are explicit: a fresh
/// random id per camera-OCR pass, and a deterministic id derived from the
/// source and external id for loyalty and provider sources, so re-ingesting
/// the same external transaction reports a duplicate instead of adding twice
/// without colliding across different providers.
/// Calls for one owner and source run one at a time (#731), and a pass that
/// applies only part of the kept items — either via `only` or because the
/// review exceeds [maxLinesPerPass] distinct products — leaves the rest
/// pending (#193).
@LazySingleton(as: IntakeApi)
class SessionIntakeApi implements IntakeApi {
  SessionIntakeApi(this._inventory, {SessionDuplicateGuard? duplicateGuard})
    : _duplicateGuard = duplicateGuard;

  final InventoryApi _inventory;
  final SessionDuplicateGuard? _duplicateGuard;

  /// Maximum distinct product lines one stock effect accepts (`firestore.rules`).
  static const int maxLinesPerPass = 100;

  /// Maximum length of an `OperationId` accepted by the effects ledger rules.
  static const int _maxOperationIdLength = 200;

  /// Tails of the running applies and reverts, keyed by owner and source.
  final Map<String, Future<void>> _running = {};

  /// Fingerprints recorded in [_duplicateGuard] per applied pass, keyed by
  /// owner and operation id, so [_revertPass] can unrecord them cleanly.
  final Map<String, PurchaseFingerprint> _recordedPassFingerprints = {};

  static final _random = Random.secure();

  @override
  Future<IntakeReview> review(IntakeSubmission submission) async {
    if (submission.channel == IntakeChannel.external &&
        (submission.externalId == null || submission.externalId!.isEmpty)) {
      throw ArgumentError('An external submit needs its external id');
    }
    final duplicateCheck = _duplicateGuard?.check(
      submission.ownerId,
      _fingerprintOf(submission),
    );
    return IntakeReview(submission, duplicateCheck: duplicateCheck);
  }

  @override
  Future<IntakeApply?> applyKept(IntakeReview review, {Set<int>? only}) =>
      _serialized(review, () => _applyKept(review, only));

  @override
  Future<RevertOutcome> revertPass(IntakeReview review, IntakePass pass) =>
      _serialized(review, () => _revertPass(review, pass));

  /// Runs [change] after every earlier change of the same owner and source
  /// finished, whether it succeeded or failed, so a double submit of the
  /// same receipt writes once (#731).
  Future<T> _serialized<T>(IntakeReview review, Future<T> Function() change) {
    final key =
        '${review.submission.ownerId.value}/${review.submission.sourceId}';
    final previous = _running[key] ?? Future<void>.value();
    final result = previous.then((_) => change());
    final tail = result.then<void>((_) {}, onError: (_) {});
    _running[key] = tail;
    tail.whenComplete(() {
      if (identical(_running[key], tail)) _running.remove(key);
    });
    return result;
  }

  Future<IntakeApply?> _applyKept(IntakeReview review, Set<int>? only) async {
    final indexes = review.pendingIndexes(only: only);
    if (indexes.isEmpty) return null;

    final operationId = review.submission.channel == IntakeChannel.camera
        ? _cameraPassId()
        : _externalPassId(review);
    final lines = <StockLine>[];
    final appliedIndexes = <int>{};
    for (final index in indexes) {
      final item = review.items[index];
      final same = lines.indexWhere(
        (line) => line.product.productId == item.product.productId,
      );
      if (same < 0) {
        if (lines.length >= maxLinesPerPass) break;
        lines.add(StockLine(product: item.product, quantity: item.quantity));
      } else {
        final line = lines[same];
        lines[same] = StockLine(
          product: line.product,
          quantity: line.quantity + item.quantity,
        );
      }
      appliedIndexes.add(index);
    }
    final outcome = await _inventory.applyStock(
      AddStockCommand(
        operationId: operationId,
        ownerId: review.submission.ownerId,
        lines: lines,
        occurredAt: DateTime.now(),
      ),
    );
    final pass = IntakePass(
      operationId: operationId,
      itemIndexes: appliedIndexes,
    );
    review.applied(pass);
    final guard = _duplicateGuard;
    if (guard != null && !outcome.duplicate) {
      final fingerprint = _fingerprintOf(
        review.submission,
        itemIndexes: appliedIndexes,
      );
      guard.record(review.submission.ownerId, fingerprint);
      _recordedPassFingerprints[_passKey(
            review.submission.ownerId,
            operationId,
          )] =
          fingerprint;
    }
    return IntakeApply(review: review, pass: pass, outcome: outcome);
  }

  PurchaseFingerprint _fingerprintOf(
    IntakeSubmission submission, {
    Set<int>? itemIndexes,
  }) {
    final isExternal = submission.channel == IntakeChannel.external;
    final registeredAt = submission.purchasedAt ?? DateTime.utc(1970);
    final includedIndexes = itemIndexes == null
        ? [for (var i = 0; i < submission.items.length; i++) i]
        : (itemIndexes.toList()..sort());
    final isFullSubmission = includedIndexes.length == submission.items.length;
    return PurchaseFingerprint.fromLineItems(
      items: [
        for (final index in includedIndexes)
          LineItem(
            id: '${submission.sourceId}:$index',
            rawName: submission.items[index].product.name,
            source: isExternal
                ? IngestionSource.loyaltyApi
                : IngestionSource.receipt,
            quantity: submission.items[index].quantity,
            barcode: submission.items[index].product.barcode,
            price: submission.items[index].price,
            purchasedAt: submission.purchasedAt,
            registeredAt: registeredAt,
          ),
      ],
      storeChain: submission.storeChain,
      totalCents: isFullSubmission ? submission.totalCents : null,
      purchasedAt: submission.purchasedAt,
      sourceId: isExternal ? submission.sourceId : null,
      externalTransactionId: isExternal ? submission.externalId : null,
    );
  }

  Future<RevertOutcome> _revertPass(
    IntakeReview review,
    IntakePass pass,
  ) async {
    final outcome = await _inventory.revertEffect(
      review.submission.ownerId,
      pass.operationId,
    );
    if (outcome.reverted) {
      review.reverted(pass);
      final recorded = _recordedPassFingerprints.remove(
        _passKey(review.submission.ownerId, pass.operationId),
      );
      if (recorded != null) {
        _duplicateGuard?.unrecord(review.submission.ownerId, recorded);
      }
    }
    return outcome;
  }

  String _passKey(OwnerId ownerId, OperationId operationId) =>
      '${ownerId.value}/${operationId.value}';

  /// A fresh operation id for one camera-OCR pass.
  OperationId _cameraPassId() => OperationId(
    'camera-${List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}',
  );

  /// The deterministic, source-namespaced operation id of an external submit's
  /// next pass. Percent-encoding prevents separator collisions across
  /// `(sourceId, externalId)` pairs and forbids `/`; disjoint `u:` (unhashed)
  /// and `h:` (SHA-256 fallback) prefixes prevent collisions between the two
  /// forms while staying within the effects ledger's 200-character limit.
  OperationId _externalPassId(IntakeReview review) {
    final pass = review.passes.length + 1;
    final source = Uri.encodeComponent(review.submission.sourceId);
    final externalId = Uri.encodeComponent(review.submission.externalId!);
    final candidate = 'u:$source:$externalId#$pass';
    if (candidate.length <= _maxOperationIdLength) {
      return OperationId(candidate);
    }
    final digest = sha256
        .convert(utf8.encode('$source:$externalId'))
        .toString();
    return OperationId('h:$digest#$pass');
  }
}
