import 'package:flutter/foundation.dart';

import '../interfaces/i_activity_repository.dart';
import '../models/activity_entry.dart';
import '../models/inbox_event.dart';
import '../models/inventory_command.dart';
import '../models/product_model.dart';
import '../services/product_service.dart';

/// The activity feed: loads the inbox page by page and reverts entries.
class ActivityController extends ChangeNotifier {
  final IActivityRepository _repository;
  final ProductService _products;
  final String? _userId;

  ActivityController(this._repository, this._products, this._userId);

  final List<InboxEvent> _events = [];
  Object? _next;
  int _generation = 0;
  bool _disposed = false;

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

  /// Reloads from the newest event.
  Future<void> refresh() => _load(null);

  Future<void> loadMore() => _load(_next);

  Future<void> _load(Object? cursor) async {
    final userId = _userId;
    if (userId == null) return;
    final generation = ++_generation;
    final page = await _repository.page(userId, cursor: cursor);
    if (generation != _generation) return;
    if (cursor == null) _events.clear();
    _events.addAll(page.events);
    _next = page.next;
    _notify();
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

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
