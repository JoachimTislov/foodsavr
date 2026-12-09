/// What the inventory domain answers to a stock command or a revert.
library;

import 'ids.dart';
import 'product_snapshot.dart';
import 'src/list_equality.dart';

/// The result of applying a [StockCommand].
///
/// When [duplicate] is true, [operationId] was already applied, so nothing
/// changed and the outcome reports the state that operation left behind.
final class StockOutcome {
  const StockOutcome({
    required this.operationId,
    required this.ownerId,
    required this.entries,
    this.duplicate = false,
  });

  factory StockOutcome.fromJson(Map<String, dynamic> json) => StockOutcome(
    operationId: OperationId.fromJson(json['operationId'] as String),
    ownerId: OwnerId.fromJson(json['ownerId'] as String),
    entries: [
      for (final entry in json['entries'] as List)
        StockEntry.fromJson(entry as Map<String, dynamic>),
    ],
    duplicate: json['duplicate'] as bool,
  );

  final OperationId operationId;
  final OwnerId ownerId;

  /// The stock of each product after the command was applied.
  final List<StockEntry> entries;

  /// True when [operationId] had already been applied and nothing changed.
  final bool duplicate;

  Map<String, dynamic> toJson() => {
    'operationId': operationId.toJson(),
    'ownerId': ownerId.toJson(),
    'entries': [for (final entry in entries) entry.toJson()],
    'duplicate': duplicate,
  };

  @override
  bool operator ==(Object other) =>
      other is StockOutcome &&
      other.operationId == operationId &&
      other.ownerId == ownerId &&
      other.duplicate == duplicate &&
      sameList(other.entries, entries);

  @override
  int get hashCode => Object.hash(runtimeType, operationId, ownerId);

  @override
  String toString() =>
      'StockOutcome($operationId, $ownerId, $entries, duplicate: $duplicate)';
}

/// The current quantity of one product in the inventory.
final class StockEntry {
  const StockEntry({
    required this.product,
    required this.quantity,
    this.entryId,
  });

  factory StockEntry.fromJson(Map<String, dynamic> json) => StockEntry(
    product: ProductSnapshot.fromJson(json['product'] as Map<String, dynamic>),
    quantity: (json['quantity'] as num).toDouble(),
    entryId: json['entryId'] == null
        ? null
        : InventoryEntryId.fromJson(json['entryId'] as String),
  );

  final ProductSnapshot product;

  /// The quantity now in stock; never negative.
  final double quantity;

  /// The inventory entry the stock is kept in, when the entry already exists.
  final InventoryEntryId? entryId;

  Map<String, dynamic> toJson() => {
    'product': product.toJson(),
    'quantity': quantity,
    'entryId': entryId?.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is StockEntry &&
      other.product == product &&
      other.quantity == quantity &&
      other.entryId == entryId;

  @override
  int get hashCode => Object.hash(runtimeType, product, quantity, entryId);

  @override
  String toString() => 'StockEntry($product, $quantity, $entryId)';
}

/// The result of reverting a stock effect by its [OperationId].
///
/// [shortfall] counts the units that could not be reverted because they were
/// already gone. For example, an addition of 5 units is reverted after 2 were
/// consumed: the remaining 3 are removed and the shortfall is 2. Stock never
/// goes negative.
final class RevertOutcome {
  const RevertOutcome({
    required this.operationId,
    required this.ownerId,
    required this.reverted,
    this.shortfall = 0,
  });

  factory RevertOutcome.fromJson(Map<String, dynamic> json) => RevertOutcome(
    operationId: OperationId.fromJson(json['operationId'] as String),
    ownerId: OwnerId.fromJson(json['ownerId'] as String),
    reverted: json['reverted'] as bool,
    shortfall: json['shortfall'] as int,
  );

  /// The operation whose effect was reverted.
  final OperationId operationId;
  final OwnerId ownerId;

  /// False when no effect with [operationId] was applied, so nothing changed.
  final bool reverted;

  /// Units that could not be reverted because they were already gone.
  final int shortfall;

  Map<String, dynamic> toJson() => {
    'operationId': operationId.toJson(),
    'ownerId': ownerId.toJson(),
    'reverted': reverted,
    'shortfall': shortfall,
  };

  @override
  bool operator ==(Object other) =>
      other is RevertOutcome &&
      other.operationId == operationId &&
      other.ownerId == ownerId &&
      other.reverted == reverted &&
      other.shortfall == shortfall;

  @override
  int get hashCode =>
      Object.hash(runtimeType, operationId, ownerId, reverted, shortfall);

  @override
  String toString() =>
      'RevertOutcome($operationId, $ownerId, reverted: $reverted, '
      'shortfall: $shortfall)';
}
