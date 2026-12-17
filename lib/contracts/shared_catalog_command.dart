/// Commands and outcomes for the shared (everyone) catalogue.
///
/// Callers mutate the shared catalog only through these commands on
/// `SharedCatalogApi`. Events stay separate from [DomainEvent] so seed
/// upserts do not enter owner history.
library;

import 'ids.dart';
import 'shared_catalog.dart';

/// Inserts or replaces one GTIN-keyed shared-catalog fact set.
final class UpsertSharedCatalogCommand {
  const UpsertSharedCatalogCommand({
    required this.operationId,
    required this.record,
    required this.occurredAt,
  });

  factory UpsertSharedCatalogCommand.fromJson(Map<String, dynamic> json) {
    return UpsertSharedCatalogCommand(
      operationId: OperationId.fromJson(json['operationId'] as String),
      record: SharedCatalogRecord.fromJson(
        json['record'] as Map<String, dynamic>,
      ),
      occurredAt: DateTime.parse(json['occurredAt'] as String),
    );
  }

  final OperationId operationId;
  final SharedCatalogRecord record;
  final DateTime occurredAt;

  Map<String, dynamic> toJson() => {
    'type': 'shared_catalog.upsert',
    'operationId': operationId.toJson(),
    'record': record.toJson(),
    'occurredAt': occurredAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is UpsertSharedCatalogCommand &&
      other.operationId == operationId &&
      other.record == record &&
      other.occurredAt.toUtc() == occurredAt.toUtc();

  @override
  int get hashCode =>
      Object.hash(runtimeType, operationId, record, occurredAt.toUtc());

  @override
  String toString() =>
      'UpsertSharedCatalogCommand($operationId, ${record.gtin.value})';
}

/// Result of applying a shared-catalog command.
sealed class SharedCatalogOutcome {
  const SharedCatalogOutcome();
}

/// The command was applied; [record] is what the shared catalog holds.
final class SharedCatalogUpserted extends SharedCatalogOutcome {
  const SharedCatalogUpserted(this.record, {required this.created});

  final SharedCatalogRecord record;

  /// True when no prior record existed for this GTIN.
  final bool created;

  @override
  bool operator ==(Object other) =>
      other is SharedCatalogUpserted &&
      other.record == record &&
      other.created == created;

  @override
  int get hashCode => Object.hash(runtimeType, record, created);

  @override
  String toString() =>
      'SharedCatalogUpserted(${record.gtin.value}, created: $created)';
}

/// The command was rejected; nothing was written.
final class SharedCatalogRejected extends SharedCatalogOutcome {
  const SharedCatalogRejected(this.reason);

  final String reason;

  @override
  bool operator ==(Object other) =>
      other is SharedCatalogRejected && other.reason == reason;

  @override
  int get hashCode => Object.hash(runtimeType, reason);

  @override
  String toString() => 'SharedCatalogRejected($reason)';
}

/// A fact the catalogue domain publishes after a successful shared upsert.
///
/// Not a [DomainEvent]: must not be written to `owners/{ownerId}/history`.
final class SharedCatalogUpsertedEvent {
  const SharedCatalogUpsertedEvent({
    required this.eventId,
    required this.operationId,
    required this.record,
    required this.created,
    required this.occurredAt,
  });

  final String eventId;
  final OperationId operationId;
  final SharedCatalogRecord record;
  final bool created;
  final DateTime occurredAt;

  String get type => 'shared_catalog.upserted';

  Map<String, dynamic> toJson() => {
    'type': type,
    'eventId': eventId,
    'operationId': operationId.toJson(),
    'record': record.toJson(),
    'created': created,
    'occurredAt': occurredAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is SharedCatalogUpsertedEvent &&
      other.eventId == eventId &&
      other.operationId == operationId &&
      other.record == record &&
      other.created == created &&
      other.occurredAt.toUtc() == occurredAt.toUtc();

  @override
  int get hashCode => Object.hash(
    runtimeType,
    eventId,
    operationId,
    record,
    created,
    occurredAt.toUtc(),
  );

  @override
  String toString() =>
      'SharedCatalogUpsertedEvent($eventId, ${record.gtin.value})';
}
