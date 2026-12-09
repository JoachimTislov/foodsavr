/// A request to change stock, addressed to the owning domain's API.
///
/// A command names its [OperationId], so applying it twice is a no-op the
/// second time and the effect it caused can be reverted by that ID.
library;

import 'ids.dart';
import 'src/list_equality.dart';
import 'stock_line.dart';

sealed class StockCommand {
  const StockCommand({
    required this.operationId,
    required this.ownerId,
    required this.lines,
    required this.occurredAt,
  });

  static StockCommand fromJson(Map<String, dynamic> json) {
    return switch (json['type']) {
      'add' => AddStockCommand(
        operationId: OperationId.fromJson(json['operationId'] as String),
        ownerId: OwnerId.fromJson(json['ownerId'] as String),
        lines: StockLine.listFromJson(json['lines']),
        occurredAt: DateTime.parse(json['occurredAt'] as String),
      ),
      'consume' => ConsumeStockCommand(
        operationId: OperationId.fromJson(json['operationId'] as String),
        ownerId: OwnerId.fromJson(json['ownerId'] as String),
        lines: StockLine.listFromJson(json['lines']),
        occurredAt: DateTime.parse(json['occurredAt'] as String),
      ),
      'discard' => DiscardStockCommand(
        operationId: OperationId.fromJson(json['operationId'] as String),
        ownerId: OwnerId.fromJson(json['ownerId'] as String),
        lines: StockLine.listFromJson(json['lines']),
        occurredAt: DateTime.parse(json['occurredAt'] as String),
      ),
      _ => throw FormatException('Unknown stock command type', json['type']),
    };
  }

  /// The kind of change, used as the `type` discriminator in JSON.
  String get type;

  final OperationId operationId;
  final OwnerId ownerId;

  /// The products and quantities the command applies to.
  final List<StockLine> lines;
  final DateTime occurredAt;

  Map<String, dynamic> toJson() => {
    'type': type,
    'operationId': operationId.toJson(),
    'ownerId': ownerId.toJson(),
    'lines': [for (final line in lines) line.toJson()],
    'occurredAt': occurredAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is StockCommand &&
      other.type == type &&
      other.operationId == operationId &&
      other.ownerId == ownerId &&
      other.occurredAt.toUtc() == occurredAt.toUtc() &&
      sameList(other.lines, lines);

  @override
  int get hashCode =>
      Object.hash(runtimeType, operationId, ownerId, occurredAt.toUtc());

  @override
  String toString() => '$runtimeType($operationId, $ownerId, $lines)';
}

/// Puts products into the inventory.
final class AddStockCommand extends StockCommand {
  const AddStockCommand({
    required super.operationId,
    required super.ownerId,
    required super.lines,
    required super.occurredAt,
  });

  @override
  String get type => 'add';
}

/// Uses up products that are in the inventory.
final class ConsumeStockCommand extends StockCommand {
  const ConsumeStockCommand({
    required super.operationId,
    required super.ownerId,
    required super.lines,
    required super.occurredAt,
  });

  @override
  String get type => 'consume';
}

/// Throws away products that are in the inventory.
final class DiscardStockCommand extends StockCommand {
  const DiscardStockCommand({
    required super.operationId,
    required super.ownerId,
    required super.lines,
    required super.occurredAt,
  });

  @override
  String get type => 'discard';
}
