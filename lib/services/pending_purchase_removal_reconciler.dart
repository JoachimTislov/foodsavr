import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../models/collection_model.dart';
import '../platform/lifecycle/app_tasks.dart';
import 'collection_service.dart';
import 'purchase_history_service.dart';

/// Settles purchase-history entries whose shopping-list removals were still
/// queued when the app last ran.
///
/// Invariant: a pending purchase is confirmed or withdrawn only from a
/// *settled* membership snapshot — one that is not from cache and has no
/// local writes still waiting for the server. An app restart while still
/// offline never withdraws: the snapshot is from cache (and usually still
/// has the queued removal as a pending write). Once the collection is loaded
/// from the server with no pending writes, the item's presence means the
/// removal was rejected or never applied; its absence means the removal
/// succeeded, including one made offline that the server later acknowledged.
@lazySingleton
class PendingPurchaseRemovalReconciler {
  PendingPurchaseRemovalReconciler(
    this._history,
    this._collections,
    this._logger,
  );

  final PurchaseHistoryService _history;
  final CollectionService _collections;
  final Logger _logger;

  /// True until pending removals have been loaded and none remain.
  bool get hasPendingWork => _history.hasUnsettledRemovals;

  Future<void> reconcile() async {
    final pending = await _history.loadAllPendingRemovals();
    for (final removal in pending) {
      try {
        await _reconcileOne(removal);
      } on Object catch (error) {
        _logger.w(
          'Pending purchase removal reconcile failed: ${error.runtimeType}',
        );
      }
    }
  }

  Future<void> _reconcileOne(PendingPurchaseRemoval removal) async {
    final (:collection, :settled) = await _collections.getSettledCollection(
      removal.collectionId,
    );
    if (!settled) return;
    if (_stillOnList(collection, removal.productId)) {
      await _history.withdraw(removal.userId, removal.entry);
      return;
    }
    await _history.clearPendingRemoval(removal);
  }

  bool _stillOnList(Collection? collection, String productId) =>
      collection != null &&
      (collection.productIds.contains(productId) ||
          collection.textItems.containsKey(productId));
}

/// Reconciles persisted shopping-list purchase removals before the app is
/// usable, so a rejection that arrived while the process was down is applied
/// before purchase history is shown.
@Named('pending_purchase_removals')
@LazySingleton(as: StartupTask)
class PendingPurchaseRemovalStartupTask implements StartupTask {
  PendingPurchaseRemovalStartupTask(this._reconciler);

  final PendingPurchaseRemovalReconciler _reconciler;

  @override
  String get id => 'pending_purchase_removals';

  /// After domain modes: membership reads do not need them, but running
  /// later keeps startup order stable as more tasks appear.
  @override
  int get priority => 20;

  @override
  Future<void> run() => _reconciler.reconcile();
}

/// Retries unsettled purchase removals when a connection returns, in case
/// startup ran while the collection snapshot was still from cache.
@Named('pending_purchase_removals')
@LazySingleton(as: OfflineSyncTask)
class PendingPurchaseRemovalSyncTask implements OfflineSyncTask {
  PendingPurchaseRemovalSyncTask(this._reconciler);

  final PendingPurchaseRemovalReconciler _reconciler;

  @override
  String get id => 'pending_purchase_removals';

  @override
  bool get hasPendingWork => _reconciler.hasPendingWork;

  @override
  Future<void> sync() => _reconciler.reconcile();
}
