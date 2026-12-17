/// In-memory shared catalog (seed and tests).
///
/// No Firestore/SQL yet: MVP acceptance is load + query by GTIN with provenance.
library;

import '../../../contracts/shared_catalog.dart';
import '../../../contracts/shared_catalog_command.dart';
import '../api.dart';

/// An in-memory [SharedCatalogApi] for seed ingestion and unit tests.
///
/// Pure Dart (no Flutter): seed scripts can `dart run` this adapter.
/// Not registered in DI yet.
class MemorySharedCatalogApi implements SharedCatalogApi {
  MemorySharedCatalogApi();

  final Map<String, SharedCatalogRecord> _byGtin = {};
  final Map<String, SharedCatalogOutcome> _byOperation = {};
  final List<SharedCatalogUpsertedEvent> _events = [];

  @override
  List<SharedCatalogUpsertedEvent> get publishedEvents =>
      List.unmodifiable(_events);

  @override
  Future<SharedCatalogOutcome> upsert(
    UpsertSharedCatalogCommand command,
  ) async {
    final prior = _byOperation[command.operationId.value];
    if (prior != null) return prior;

    final rejection = _validate(command.record);
    if (rejection != null) {
      _byOperation[command.operationId.value] = rejection;
      return rejection;
    }

    final gtin = command.record.gtin.value;
    final created = !_byGtin.containsKey(gtin);
    _byGtin[gtin] = command.record;
    final outcome = SharedCatalogUpserted(command.record, created: created);
    _byOperation[command.operationId.value] = outcome;
    _events.add(
      SharedCatalogUpsertedEvent(
        eventId: command.operationId.value,
        operationId: command.operationId,
        record: command.record,
        created: created,
        occurredAt: command.occurredAt,
      ),
    );
    return outcome;
  }

  @override
  Future<SharedCatalogRecord?> getByGtin(Gtin gtin) async =>
      _byGtin[gtin.value];

  @override
  Future<List<SharedCatalogRecord>> list({int? limit}) async {
    final records = _byGtin.values.toList()
      ..sort((a, b) => a.gtin.value.compareTo(b.gtin.value));
    if (limit == null) return records;
    if (limit <= 0) return const [];
    return records.take(limit).toList();
  }

  @override
  Future<int> loadSeed(Iterable<SharedCatalogRecord> records) async {
    var loaded = 0;
    for (final record in records) {
      if (_validate(record) != null) continue;
      _byGtin[record.gtin.value] = record;
      loaded++;
    }
    return loaded;
  }

  /// Clears every record, operation, and event.
  void clear() {
    _byGtin.clear();
    _byOperation.clear();
    _events.clear();
  }

  SharedCatalogRejected? _validate(SharedCatalogRecord record) {
    if (record.name.trim().isEmpty) {
      return const SharedCatalogRejected('name must not be blank');
    }
    if (record.provenance.sourceId.trim().isEmpty) {
      return const SharedCatalogRejected('provenance.sourceId is required');
    }
    if (record.provenance.confidence < 0 || record.provenance.confidence > 1) {
      return const SharedCatalogRejected(
        'provenance.confidence must be between 0 and 1',
      );
    }
    if (record.netContent != null && record.netContent! <= 0) {
      return const SharedCatalogRejected('netContent must be positive');
    }
    return null;
  }
}
