import 'dart:math';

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
/// external id for loyalty and provider sources, so re-ingesting the same
/// external transaction reports a duplicate instead of adding twice.
/// Calls for one owner and source run one at a time (#731), and a pass that
/// applies only part of the kept items leaves the rest pending (#193).
@LazySingleton(as: IntakeApi)
class SessionIntakeApi implements IntakeApi {
  SessionIntakeApi(this._inventory);

  final InventoryApi _inventory;

  /// Tails of the running applies and reverts, keyed by owner and source.
  final Map<String, Future<void>> _running = {};

  static final _random = Random.secure();

  @override
  Future<IntakeReview> review(IntakeSubmission submission) async {
    if (submission.channel == IntakeChannel.external &&
        (submission.externalId == null || submission.externalId!.isEmpty)) {
      throw ArgumentError('An external submit needs its external id');
    }
    return IntakeReview(submission);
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
    for (final index in indexes) {
      final item = review.items[index];
      final same = lines.indexWhere(
        (line) => line.product.productId == item.product.productId,
      );
      if (same < 0) {
        lines.add(StockLine(product: item.product, quantity: item.quantity));
      } else {
        final line = lines[same];
        lines[same] = StockLine(
          product: line.product,
          quantity: line.quantity + item.quantity,
        );
      }
    }
    final outcome = await _inventory.applyStock(
      AddStockCommand(
        operationId: operationId,
        ownerId: review.submission.ownerId,
        lines: lines,
        occurredAt: DateTime.now(),
      ),
    );
    final pass = IntakePass(operationId: operationId, itemIndexes: indexes);
    review.applied(pass);
    return IntakeApply(review: review, pass: pass, outcome: outcome);
  }

  Future<RevertOutcome> _revertPass(
    IntakeReview review,
    IntakePass pass,
  ) async {
    final outcome = await _inventory.revertEffect(
      review.submission.ownerId,
      pass.operationId,
    );
    if (outcome.reverted) review.reverted(pass);
    return outcome;
  }

  /// A fresh operation id for one camera-OCR pass.
  OperationId _cameraPassId() => OperationId(
    'camera-${List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}',
  );

  /// The deterministic operation id of an external submit's [n]th pass.
  OperationId _externalPassId(IntakeReview review) => OperationId(
    '${review.submission.externalId}#${review.passes.length + 1}',
  );
}
