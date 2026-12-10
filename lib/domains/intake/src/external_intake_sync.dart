import 'package:core/core.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../../../contracts/domain_event.dart';
import '../../../contracts/ids.dart';
import '../../../contracts/product_snapshot.dart';
import '../../../contracts/purchase_observed.dart';
import '../../../platform/events/domain_event_bus.dart';
import '../api.dart';

/// The stateless [ExternalIntakeSync] adapter (ADR 0013, S5).
///
/// It pulls the purchase pages of every connected source of the registry,
/// turns each transaction into an [IntakeSubmission.external], and runs it
/// through [IntakeApi]. It holds no state and writes nothing: the only
/// writes are the stock effects [IntakeApi.applyKept] asks the inventory
/// domain for, under operation ids that derive deterministically from the
/// source and the transaction, so a replay of the same listing applies
/// once whatever the session. What was observed is published to the
/// [DomainEventBus] in the normalized [PurchaseObserved] shape; the raw
/// external payload never leaves this process.
@LazySingleton(as: ExternalIntakeSync)
class SessionExternalIntakeSync implements ExternalIntakeSync {
  SessionExternalIntakeSync(
    this._sources,
    this._intake, {
    DomainEventBus? eventBus,
    Logger? logger,
  }) : _eventBus = eventBus,
       _logger = logger;

  final ExternalSourceRegistry _sources;
  final IntakeApi _intake;
  final DomainEventBus? _eventBus;
  final Logger? _logger;
  final Normalizer _normalizer = Normalizer();

  /// A source that keeps handing back a fresh cursor forever ends here.
  static const int maxPagesPerSource = 100;

  @override
  Future<ExternalIntakeSyncResult> sync(
    OwnerId ownerId, {
    bool apply = false,
  }) async {
    final reviews = <IntakeReview>[];
    final applied = <IntakeApply>[];
    final skipped = <String>[];
    final failed = <String>[];
    for (final source in _sources.withPurchaseHistory) {
      try {
        await _syncSource(
          source,
          ownerId,
          apply: apply,
          reviews: reviews,
          applied: applied,
        );
      } on ExternalSourceNotConnectedException {
        skipped.add(source.id);
      } on Object catch (error) {
        // Fail-soft: one broken source never stops the others. Only the
        // error type is logged; its message may carry source data.
        failed.add(source.id);
        _logger?.w(
          'External intake sync failed on ${source.id}: '
          '${error.runtimeType}',
        );
      }
    }
    return ExternalIntakeSyncResult(
      reviews: reviews,
      applied: applied,
      skippedSources: skipped,
      failedSources: failed,
    );
  }

  Future<void> _syncSource(
    ExternalPurchaseSource source,
    OwnerId ownerId, {
    required bool apply,
    required List<IntakeReview> reviews,
    required List<IntakeApply> applied,
  }) async {
    // Follow the cursors until the source has nothing newer. A repeated
    // cursor, an empty page, or the page cap ends the loop, so a source
    // that hands back its latest cursor every time is read once.
    String? cursor;
    final cursors = <String>{};
    for (var page = 0; page < maxPagesPerSource; page++) {
      final result = await source.listTransactions(since: cursor);
      for (final transaction in result.transactions) {
        if (transaction.externalId.isEmpty) continue;
        final linesById = {
          for (final line in transaction.lines) line.externalId: line,
        };
        final submission = IntakeSubmission.external(
          ownerId: ownerId,
          sourceId: source.id,
          externalId: transaction.externalId,
          storeChain: transaction.chain,
          purchasedAt: transaction.purchasedAt,
          items: [
            for (final line in transaction.lines)
              IntakeItem(
                product: _snapshot(line),
                quantity: line.quantity,
                price: line.price,
              ),
          ],
        );
        final review = await _intake.review(submission);
        reviews.add(review);
        if (apply) {
          final pass = await _intake.applyKept(review);
          if (pass != null) applied.add(pass);
        }
        await _publish(source, ownerId, transaction, review.items, linesById);
      }
      cursor = result.nextCursor;
      if (cursor == null ||
          result.transactions.isEmpty ||
          !cursors.add(cursor)) {
        return;
      }
    }
  }

  /// The snapshot a line's items, stock effects, and events carry: the
  /// source's product id, a name normalized by `core`, and the barcode.
  ProductSnapshot _snapshot(ExternalPurchaseLine line) {
    final normalized = _normalizer.normalize(line.name);
    final name = normalized.name.trim().isNotEmpty
        ? normalized.name
        : line.name;
    return ProductSnapshot(
      productId: ProductId(line.externalId),
      name: name,
      barcode: line.barcode,
    );
  }

  /// Publishes what one transaction showed, when a bus is wired: the
  /// normalized purchase only, never the raw payload. The observation id
  /// is deterministic, so recording a replay adds nothing.
  Future<void> _publish(
    ExternalPurchaseSource source,
    OwnerId ownerId,
    ExternalPurchaseTransaction transaction,
    List<IntakeItem> items,
    Map<String, ExternalPurchaseLine> linesById,
  ) async {
    final bus = _eventBus;
    if (bus == null || items.isEmpty) return;
    final observationId =
        'purchase:'
        '${Uri.encodeComponent(source.id)}:'
        '${Uri.encodeComponent(transaction.externalId)}';
    final occurredAt = transaction.purchasedAt ?? DateTime.now();
    await bus.publish(
      PurchaseRecorded(
        eventId: observationId,
        ownerId: ownerId,
        occurredAt: occurredAt,
        observation: PurchaseObserved(
          observationId: observationId,
          ownerId: ownerId,
          occurredAt: occurredAt,
          store: transaction.chain,
          items: [
            for (final item in items)
              PurchasedItem(
                product: item.product,
                quantity: item.quantity,
                unitPrice: linesById[item.product.productId.value]?.price,
                currency: linesById[item.product.productId.value]?.currency,
              ),
          ],
        ),
      ),
    );
  }
}
