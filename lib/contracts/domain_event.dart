/// A fact that a domain publishes after it changed stock or a list.
///
/// Producers publish these to the `DomainEventBus`; they never import the
/// domain that records history. Every event carries its own ID, the owner it
/// belongs to, when it happened, and the schema version of its JSON.
library;

import 'ids.dart';
import 'purchase_observed.dart';
import 'src/list_equality.dart';
import 'stock_line.dart';

sealed class DomainEvent {
  const DomainEvent({
    required this.eventId,
    required this.ownerId,
    required this.occurredAt,
  });

  /// Version of the JSON shape of every event. It changes only when a shape
  /// changes in a way an old reader cannot handle.
  static const schemaVersion = 1;

  /// Rebuilds an event from its JSON form.
  ///
  /// Throws a [FormatException] when [json] holds an unknown event `type` or
  /// a schema version other than [schemaVersion].
  static DomainEvent fromJson(Map<String, dynamic> json) {
    if (json['schemaVersion'] != schemaVersion) {
      throw FormatException(
        'Unsupported event schema version',
        json['schemaVersion'],
      );
    }
    final common = (
      eventId: json['eventId'] as String,
      ownerId: OwnerId.fromJson(json['ownerId'] as String),
      occurredAt: DateTime.parse(json['occurredAt'] as String),
    );
    switch (json['type']) {
      case 'stock.added':
        return StockAdded(
          eventId: common.eventId,
          ownerId: common.ownerId,
          occurredAt: common.occurredAt,
          operationId: OperationId.fromJson(json['operationId'] as String),
          lines: StockLine.listFromJson(json['lines']),
        );
      case 'stock.consumed':
        return StockConsumed(
          eventId: common.eventId,
          ownerId: common.ownerId,
          occurredAt: common.occurredAt,
          operationId: OperationId.fromJson(json['operationId'] as String),
          lines: StockLine.listFromJson(json['lines']),
        );
      case 'stock.discarded':
        return StockDiscarded(
          eventId: common.eventId,
          ownerId: common.ownerId,
          occurredAt: common.occurredAt,
          operationId: OperationId.fromJson(json['operationId'] as String),
          lines: StockLine.listFromJson(json['lines']),
        );
      case 'stock.effectReverted':
        return StockEffectReverted(
          eventId: common.eventId,
          ownerId: common.ownerId,
          occurredAt: common.occurredAt,
          operationId: OperationId.fromJson(json['operationId'] as String),
          effect: StockEffectKind.values.byName(json['effect'] as String),
          shortfall: json['shortfall'] as int,
        );
      case 'list.itemBought':
        return ItemBought(
          eventId: common.eventId,
          ownerId: common.ownerId,
          occurredAt: common.occurredAt,
          listEntryId: ListEntryId.fromJson(json['listEntryId'] as String),
          line: StockLine.fromJson(json['line'] as Map<String, dynamic>),
        );
      case 'list.itemBuyRejected':
        return ItemBuyRejected(
          eventId: common.eventId,
          ownerId: common.ownerId,
          occurredAt: common.occurredAt,
          listEntryId: ListEntryId.fromJson(json['listEntryId'] as String),
          line: StockLine.fromJson(json['line'] as Map<String, dynamic>),
        );
      case 'purchase.recorded':
        return PurchaseRecorded(
          eventId: common.eventId,
          ownerId: common.ownerId,
          occurredAt: common.occurredAt,
          observation: PurchaseObserved.fromJson(
            json['observation'] as Map<String, dynamic>,
          ),
        );
      default:
        throw FormatException('Unknown event type', json['type']);
    }
  }

  /// The event kind, used as the `type` discriminator in JSON.
  String get type;

  final String eventId;
  final OwnerId ownerId;

  /// When the change happened. JSON holds it in UTC, and equality compares
  /// instants, so a local time equals its serialized form.
  final DateTime occurredAt;

  Map<String, dynamic> toJson();

  /// The fields every event shares.
  Map<String, dynamic> toJsonBase() => {
    'type': type,
    'schemaVersion': schemaVersion,
    'eventId': eventId,
    'ownerId': ownerId.toJson(),
    'occurredAt': occurredAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is DomainEvent &&
      other.type == type &&
      other.eventId == eventId &&
      other.ownerId == ownerId &&
      other.occurredAt.toUtc() == occurredAt.toUtc();

  @override
  int get hashCode =>
      Object.hash(runtimeType, eventId, ownerId, occurredAt.toUtc());

  @override
  String toString() => '$runtimeType($eventId, $ownerId, $occurredAt)';
}

/// The kind of stock effect a revert undoes.
enum StockEffectKind { add, consume, discard }

/// Stock was added to the inventory.
final class StockAdded extends DomainEvent {
  const StockAdded({
    required super.eventId,
    required super.ownerId,
    required super.occurredAt,
    required this.operationId,
    required this.lines,
  });

  @override
  String get type => 'stock.added';

  final OperationId operationId;
  final List<StockLine> lines;

  @override
  Map<String, dynamic> toJson() => {
    ...toJsonBase(),
    'operationId': operationId.toJson(),
    'lines': [for (final line in lines) line.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is StockAdded &&
      other.operationId == operationId &&
      sameList(other.lines, lines);

  @override
  int get hashCode => Object.hash(super.hashCode, operationId);

  @override
  String toString() => '$runtimeType($eventId, $operationId, $lines)';
}

/// Stock was used up from the inventory.
final class StockConsumed extends DomainEvent {
  const StockConsumed({
    required super.eventId,
    required super.ownerId,
    required super.occurredAt,
    required this.operationId,
    required this.lines,
  });

  @override
  String get type => 'stock.consumed';

  final OperationId operationId;
  final List<StockLine> lines;

  @override
  Map<String, dynamic> toJson() => {
    ...toJsonBase(),
    'operationId': operationId.toJson(),
    'lines': [for (final line in lines) line.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is StockConsumed &&
      other.operationId == operationId &&
      sameList(other.lines, lines);

  @override
  int get hashCode => Object.hash(super.hashCode, operationId);

  @override
  String toString() => '$runtimeType($eventId, $operationId, $lines)';
}

/// Stock was thrown away from the inventory.
final class StockDiscarded extends DomainEvent {
  const StockDiscarded({
    required super.eventId,
    required super.ownerId,
    required super.occurredAt,
    required this.operationId,
    required this.lines,
  });

  @override
  String get type => 'stock.discarded';

  final OperationId operationId;
  final List<StockLine> lines;

  @override
  Map<String, dynamic> toJson() => {
    ...toJsonBase(),
    'operationId': operationId.toJson(),
    'lines': [for (final line in lines) line.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is StockDiscarded &&
      other.operationId == operationId &&
      sameList(other.lines, lines);

  @override
  int get hashCode => Object.hash(super.hashCode, operationId);

  @override
  String toString() => '$runtimeType($eventId, $operationId, $lines)';
}

/// A stock effect was reverted.
///
/// [shortfall] counts the units that could not be reverted because they were
/// already gone, as in `RevertOutcome`.
final class StockEffectReverted extends DomainEvent {
  const StockEffectReverted({
    required super.eventId,
    required super.ownerId,
    required super.occurredAt,
    required this.operationId,
    required this.effect,
    this.shortfall = 0,
  });

  @override
  String get type => 'stock.effectReverted';

  /// The operation whose effect was reverted.
  final OperationId operationId;

  /// The kind of effect that was reverted.
  final StockEffectKind effect;

  /// Units that could not be reverted because they were already gone.
  final int shortfall;

  @override
  Map<String, dynamic> toJson() => {
    ...toJsonBase(),
    'operationId': operationId.toJson(),
    'effect': effect.name,
    'shortfall': shortfall,
  };

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is StockEffectReverted &&
      other.operationId == operationId &&
      other.effect == effect &&
      other.shortfall == shortfall;

  @override
  int get hashCode =>
      Object.hash(super.hashCode, operationId, effect, shortfall);

  @override
  String toString() =>
      '$runtimeType($eventId, $operationId, $effect, shortfall: $shortfall)';
}

/// A shopping-list entry was bought and became stock in the inventory.
final class ItemBought extends DomainEvent {
  const ItemBought({
    required super.eventId,
    required super.ownerId,
    required super.occurredAt,
    required this.listEntryId,
    required this.line,
  });

  @override
  String get type => 'list.itemBought';

  final ListEntryId listEntryId;

  /// The product bought and its quantity.
  final StockLine line;

  @override
  Map<String, dynamic> toJson() => {
    ...toJsonBase(),
    'listEntryId': listEntryId.toJson(),
    'line': line.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is ItemBought &&
      other.listEntryId == listEntryId &&
      other.line == line;

  @override
  int get hashCode => Object.hash(super.hashCode, listEntryId, line);

  @override
  String toString() => '$runtimeType($eventId, $listEntryId, $line)';
}

/// A bought shopping-list entry could not become stock, so the buy was undone.
///
/// The item stays on its list; a later retry starts clean.
final class ItemBuyRejected extends DomainEvent {
  const ItemBuyRejected({
    required super.eventId,
    required super.ownerId,
    required super.occurredAt,
    required this.listEntryId,
    required this.line,
  });

  @override
  String get type => 'list.itemBuyRejected';

  final ListEntryId listEntryId;

  /// The product whose buy was rejected and its quantity.
  final StockLine line;

  @override
  Map<String, dynamic> toJson() => {
    ...toJsonBase(),
    'listEntryId': listEntryId.toJson(),
    'line': line.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is ItemBuyRejected &&
      other.listEntryId == listEntryId &&
      other.line == line;

  @override
  int get hashCode => Object.hash(super.hashCode, listEntryId, line);

  @override
  String toString() => '$runtimeType($eventId, $listEntryId, $line)';
}

/// An opt-in observation of a purchase was recorded.
final class PurchaseRecorded extends DomainEvent {
  const PurchaseRecorded({
    required super.eventId,
    required super.ownerId,
    required super.occurredAt,
    required this.observation,
  });

  @override
  String get type => 'purchase.recorded';

  final PurchaseObserved observation;

  @override
  Map<String, dynamic> toJson() => {
    ...toJsonBase(),
    'observation': observation.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is PurchaseRecorded &&
      other.observation == observation;

  @override
  int get hashCode => Object.hash(super.hashCode, observation);

  @override
  String toString() => '$runtimeType($eventId, $observation)';
}
