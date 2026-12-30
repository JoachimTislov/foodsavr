/// Local pure-Dart [SharedCatalogApi] adapter with persistence callbacks.
library;

import '../../catalog.dart';

/// Persistence-friendly [SharedCatalogApi] wrapping [MemorySharedCatalogApi].
class LocalSharedCatalogApi implements SharedCatalogApi {
  LocalSharedCatalogApi({
    Iterable<SharedCatalogRecord> initialRecords = const [],
    Future<void> Function()? onChanged,
  }) : _onChanged = onChanged {
    final valid = initialRecords.where(_isValid).toList();
    if (valid.isNotEmpty) {
      _delegate.loadSeed(valid);
      for (final record in valid) {
        _persisted[record.gtin.value] = record;
      }
    }
  }

  final MemorySharedCatalogApi _delegate = MemorySharedCatalogApi();
  final Map<String, SharedCatalogRecord> _persisted = {};
  final Future<void> Function()? _onChanged;

  /// Current records ordered by GTIN ascending for snapshot serialization.
  List<SharedCatalogRecord> exportRecords() {
    final records = _persisted.values.toList()
      ..sort((a, b) => a.gtin.value.compareTo(b.gtin.value));
    return List.unmodifiable(records);
  }

  void clear() {
    _delegate.clear();
    _persisted.clear();
  }

  @override
  List<SharedCatalogUpsertedEvent> get publishedEvents =>
      _delegate.publishedEvents;

  @override
  Future<SharedCatalogOutcome> upsert(
    UpsertSharedCatalogCommand command,
  ) async {
    final outcome = await _delegate.upsert(command);
    if (outcome is SharedCatalogUpserted) {
      _persisted[outcome.record.gtin.value] = outcome.record;
      await _onChanged?.call();
    }
    return outcome;
  }

  @override
  Future<SharedCatalogRecord?> getByGtin(Gtin gtin) =>
      _delegate.getByGtin(gtin);

  @override
  Future<List<SharedCatalogRecord>> list({int? limit}) =>
      _delegate.list(limit: limit);

  @override
  Future<int> loadSeed(Iterable<SharedCatalogRecord> records) async {
    final list = records.toList();
    final loaded = await _delegate.loadSeed(list);
    if (loaded > 0) {
      for (final record in list) {
        if (_isValid(record)) {
          _persisted[record.gtin.value] = record;
        }
      }
      await _onChanged?.call();
    }
    return loaded;
  }

  static bool _isValid(SharedCatalogRecord record) =>
      record.name.trim().isNotEmpty &&
      record.provenance.sourceId.trim().isNotEmpty &&
      record.provenance.confidence >= 0 &&
      record.provenance.confidence <= 1 &&
      (record.netContent == null || record.netContent! > 0);
}
