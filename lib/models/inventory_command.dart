/// What happened to units that left the inventory, or (for [dismissed]) that an
/// earlier command was undone. Values match `payload.type` of a `userCommand`
/// raw event (`specs/contracts/raw-event.schema.json`).
enum InventoryCommandType { consumed, discarded, dismissed }

/// Units taken from one expiry entry; a null [expirationDate] is the
/// non-expiring pool.
typedef StockTake = ({
  DateTime? expirationDate,
  int quantity,
  bool estimated,
  DateTime? registeredAt,
  bool unmatched,
});

/// One user command for the event inbox (ADR 0005).
class InventoryCommand {
  /// Client-generated id, unique per command.
  final String externalId;
  final InventoryCommandType type;
  final String productId;
  final int quantity;
  final DateTime? expirationDate;
  final DateTime occurredAt;

  /// Expiry metadata used when undoing a stock change.
  final bool estimated;
  final DateTime? registeredAt;
  final bool unmatched;

  /// Snapshot so history survives deleting the product.
  final String? productName;
  final String? barcode;
  final String? category;

  /// For [InventoryCommandType.dismissed]: the inbox id of the undone command.
  final String? dismissesEventId;

  const InventoryCommand({
    required this.externalId,
    required this.type,
    required this.productId,
    required this.quantity,
    required this.occurredAt,
    this.expirationDate,
    this.estimated = false,
    this.registeredAt,
    this.unmatched = false,
    this.productName,
    this.barcode,
    this.category,
    this.dismissesEventId,
  });

  /// Inbox document id: `source:provider:externalId`.
  String get id => 'userCommand:app:$externalId';
}
