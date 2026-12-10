import 'package:flutter/foundation.dart';

import '../contracts/ids.dart';
import '../contracts/domain_event.dart';
import '../domains/insights/api.dart';
import '../domains/inventory/api.dart';
import '../interfaces/i_activity_repository.dart';
import '../models/activity_entry.dart';
import '../models/inbox_event.dart';
import '../models/inventory_command.dart';
import '../models/product_model.dart';
import '../services/product_service.dart';

/// The activity feed: loads the inbox page by page and reverts entries.
///
/// Beside the legacy inbox, the feed also lists the owner's domain history
/// through [InsightsApi] when one is registered: both sources are merged,
/// newest first, and a domain stock event can be reverted through
/// [InventoryApi.revertEffect].
class ActivityController extends ChangeNotifier {
  /// How many domain history events one refresh lists.
  static const int domainFeedLimit = 50;

  /// The domain event kinds the feed shows a row for.
  static const Set<ActivityKind> domainKinds = {
    ActivityKind.added,
    ActivityKind.consumed,
    ActivityKind.discarded,
  };

  final IActivityRepository _repository;
  final ProductService _products;
  final String? _userId;

  /// The insights domain's activity feed; null keeps the feed legacy-only.
  final InsightsApi? insightsApi;

  /// The inventory domain's revert; null hides the domain rows' revert.
  final InventoryApi? inventoryApi;

  ActivityController(
    this._repository,
    this._products,
    this._userId, {
    this.insightsApi,
    this.inventoryApi,
  });

  final List<InboxEvent> _events = [];
  Object? _next;
  int _generation = 0;
  bool _disposed = false;

  /// The domain feed, newest first, deduplicated by event id.
  List<ActivityFeedEntry> _domainFeed = const [];

  /// The operation ids whose effect a revert already undid.
  final Set<String> _revertedOperationIds = {};

  /// The entry being reverted.
  String? get reverting => _reverting;
  String? _reverting;

  bool get hasMore => _next != null;

  List<ActivityEntry> get entries {
    final entries = ActivityEntry.fromEvents(_events);
    // The oldest action may continue on the next page.
    if (hasMore && entries.lastOrNull is CommandEntry) entries.removeLast();
    return entries;
  }

  /// Every displayable row, newest first: the legacy inbox entries and the
  /// domain history events merged, with a domain event dropped when the
  /// same action is already listed from the inbox. Two rows at the same
  /// instant keep their source's order, the legacy one first.
  List<ActivityFeedRow> get rows {
    final inboxIds = {for (final event in _events) event.id};
    final legacy = [for (final entry in entries) LegacyActivityRow(entry)];
    final domain = [
      for (final row in _domainRows)
        if (!inboxIds.contains(row.key)) row,
    ];
    final merged = <ActivityFeedRow>[];
    var inboxIndex = 0;
    var domainIndex = 0;
    while (inboxIndex < legacy.length || domainIndex < domain.length) {
      if (domainIndex >= domain.length) {
        merged.add(legacy[inboxIndex++]);
      } else if (inboxIndex >= legacy.length ||
          domain[domainIndex].time.isAfter(legacy[inboxIndex].time)) {
        merged.add(domain[domainIndex++]);
      } else {
        merged.add(legacy[inboxIndex++]);
      }
    }
    return merged;
  }

  List<DomainActivityRow> get _domainRows => [
    for (final entry in _domainFeed)
      if (domainKinds.contains(entry.kind)) ...[
        () {
          final operationId = _operationIdOf(entry);
          final reverted = _revertedOperationIds.contains(operationId?.value);
          return DomainActivityRow(
            entry: entry,
            reverted: reverted,
            canRevert: !reverted && inventoryApi != null && operationId != null,
          );
        }(),
      ],
  ];

  /// The operation a domain event's effect lives under, when it has one.
  static OperationId? _operationIdOf(ActivityFeedEntry entry) =>
      switch (entry.sourceEvent) {
        StockAdded(:final operationId) => operationId,
        StockConsumed(:final operationId) => operationId,
        StockDiscarded(:final operationId) => operationId,
        StockEffectReverted(:final operationId) => operationId,
        _ => null,
      };

  /// Reloads from the newest event.
  Future<void> refresh() => _load(null);

  Future<void> loadMore() => _load(_next);

  Future<void> _load(Object? cursor) async {
    final userId = _userId;
    if (userId == null) return;
    final generation = ++_generation;
    final page = await _repository.page(userId, cursor: cursor);
    // The domain feed is only listed on a refresh: paging the inbox does
    // not change it.
    final domain = cursor == null ? await _loadDomainFeed(userId) : null;
    if (generation != _generation) return;
    if (cursor == null) _events.clear();
    _events.addAll(page.events);
    if (domain != null) {
      _domainFeed = domain.feed;
      _revertedOperationIds
        ..clear()
        ..addAll(domain.revertedOperationIds);
    }
    _next = page.next;
    _notify();
  }

  /// The domain's newest events, newest first; a failing read keeps the
  /// previous list, so the legacy feed stays usable.
  Future<({List<ActivityFeedEntry> feed, Set<String> revertedOperationIds})?>
  _loadDomainFeed(String userId) async {
    final api = insightsApi;
    if (api == null) return null;
    try {
      final feed = await api.getActivityFeed(
        OwnerId(userId),
        limit: domainFeedLimit,
      );
      final seen = <String>{};
      final reverted = {
        for (final entry in feed)
          if (entry.kind == ActivityKind.reverted)
            ?_operationIdOf(entry)?.value,
      };
      return (
        feed: [
          for (final entry in feed)
            if (seen.add(entry.eventId)) entry,
        ],
        revertedOperationIds: reverted,
      );
    } catch (_) {
      return null;
    }
  }

  /// Removes what an import added, or puts used or thrown-away units back.
  Future<void> revert(ActivityEntry entry) async {
    final userId = _userId;
    if (userId == null || _reverting != null || entry.reverted) return;
    if (entry is CommandEntry && entry.productRemoved) return;
    _reverting = entry.id;
    _notify();
    try {
      switch (entry) {
        case ImportEntry():
          await _products.revertImport(userId, entry.id, entry.productIds);
        case CommandEntry():
          await _products.undoStockCommand(
            StockCommandResult(
              product: Product(
                id: entry.commands.first.productId,
                name: entry.productName ?? '',
                description: '',
                userId: userId,
              ),
              commands: entry.commands,
            ),
          );
      }
      // Shown at once, also while the write is still queued offline.
      final dismissed = switch (entry) {
        ImportEntry() => [entry.id],
        CommandEntry() => [for (final c in entry.commands) c.id],
      };
      final now = DateTime.now();
      _events.insertAll(0, [
        for (final id in dismissed)
          InboxEvent(
            id: 'local:$id',
            source: 'userCommand',
            receivedAt: now,
            occurredAt: now,
            payload: {
              'type': InventoryCommandType.dismissed.name,
              'dismissesEventId': id,
              if (entry is ImportEntry) 'productIds': entry.productIds,
            },
          ),
      ]);
    } finally {
      _reverting = null;
      _notify();
    }
  }

  /// Puts back the units of one domain history entry, once.
  ///
  /// A [DomainPausedException] propagates so the view can explain it; any
  /// other failure is rethrown for the view's error handling.
  Future<void> revertDomain(ActivityFeedEntry entry) async {
    final userId = _userId;
    final inventory = inventoryApi;
    final operationId = _operationIdOf(entry);
    if (userId == null ||
        inventory == null ||
        operationId == null ||
        _reverting != null) {
      return;
    }
    if (_revertedOperationIds.contains(operationId.value)) return;
    _reverting = entry.eventId;
    _notify();
    try {
      await inventory.revertEffect(OwnerId(userId), operationId);
      _revertedOperationIds.add(operationId.value);
    } finally {
      _reverting = null;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// One row of the merged activity feed.
sealed class ActivityFeedRow {
  const ActivityFeedRow();

  /// The row's stable identity, also its deduplication key.
  String get key;

  /// When the row's action happened, newest first.
  DateTime get time;
}

/// A legacy inbox entry.
final class LegacyActivityRow extends ActivityFeedRow {
  const LegacyActivityRow(this.entry);

  final ActivityEntry entry;

  @override
  String get key => entry.id;

  @override
  DateTime get time => entry.time;
}

/// A domain history event.
final class DomainActivityRow extends ActivityFeedRow {
  const DomainActivityRow({
    required this.entry,
    required this.reverted,
    required this.canRevert,
  });

  final ActivityFeedEntry entry;

  /// Whether a revert already undid the entry's effect.
  final bool reverted;

  /// Whether the inventory domain can revert the entry's effect.
  final bool canRevert;

  @override
  String get key => entry.eventId;

  @override
  DateTime get time => entry.occurredAt;
}
