import 'inbox_event.dart';
import 'inventory_command.dart';

/// One row of the activity feed: an import or one user action.
sealed class ActivityEntry {
  /// Id of the entry's first inbox event.
  final String id;
  final DateTime time;
  final bool reverted;

  const ActivityEntry({
    required this.id,
    required this.time,
    required this.reverted,
  });

  /// The entries of [events] (newest first), one per import and one per user
  /// action. Undo events only mark what they dismiss as reverted.
  static List<ActivityEntry> fromEvents(List<InboxEvent> events) {
    final dismissed = {
      for (final event in events)
        if (event.payload['type'] == InventoryCommandType.dismissed.name)
          event.payload['dismissesEventId'],
    };
    // Reverting an import deletes its products.
    final removed = {
      for (final event in events)
        if (event.payload['type'] == InventoryCommandType.dismissed.name)
          ...?event.payload['productIds'] as List?,
    };
    final actions = <String, List<InboxEvent>>{};
    for (final event in events) {
      final key = _actionKey(event);
      if (key != null) (actions[key] ??= []).add(event);
    }
    return [
      for (final group in actions.values)
        if (group.first.source == 'receipt')
          ImportEntry._(group.first, dismissed.contains(group.first.id))
        else
          CommandEntry._(
            group,
            group.every((event) => dismissed.contains(event.id)),
            removed.contains(group.first.payload['productId']),
          ),
    ];
  }

  /// Events of one action share a key; null for events without a row.
  static String? _actionKey(InboxEvent event) {
    if (event.source == 'receipt') return event.id;
    if (event.source != 'userCommand') return null;
    final type = event.payload['type'];
    if (type != InventoryCommandType.consumed.name &&
        type != InventoryCommandType.discarded.name) {
      return null;
    }
    return '$type|${event.payload['productId']}|'
        '${event.occurredAt.microsecondsSinceEpoch}';
  }
}

/// A receipt and the products it added.
final class ImportEntry extends ActivityEntry {
  final String? store;
  final int itemCount;
  final List<String> productIds;

  ImportEntry._(InboxEvent event, bool reverted)
    : store = event.payload['store'] as String?,
      productIds = _ids(event),
      itemCount =
          (event.payload['itemCount'] as num?)?.toInt() ?? _ids(event).length,
      super(id: event.id, time: event.receivedAt, reverted: reverted);

  static List<String> _ids(InboxEvent event) =>
      (event.payload['productIds'] as List?)?.cast<String>() ?? const [];
}

/// Units of one product that were used or thrown away.
final class CommandEntry extends ActivityEntry {
  final List<InventoryCommand> commands;

  /// The product is gone, so the units cannot be put back.
  final bool productRemoved;

  CommandEntry._(List<InboxEvent> events, bool reverted, this.productRemoved)
    : commands = [for (final event in events) _command(event)],
      super(
        id: events.first.id,
        time: events.first.receivedAt,
        reverted: reverted,
      );

  InventoryCommandType get type => commands.first.type;
  String? get productName => commands.first.productName;
  int get quantity => commands.fold(0, (sum, c) => sum + c.quantity);

  static InventoryCommand _command(InboxEvent event) {
    final payload = event.payload;
    return InventoryCommand(
      externalId: event.id.substring(event.id.lastIndexOf(':') + 1),
      type: InventoryCommandType.values.byName(payload['type'] as String),
      productId: payload['productId'] as String,
      quantity: (payload['quantity'] as num).toInt(),
      expirationDate: DateTime.tryParse(
        payload['expirationDate'] as String? ?? '',
      )?.toLocal(),
      estimated: payload['estimated'] == true,
      unmatched: payload['unmatched'] == true,
      registeredAt: DateTime.tryParse(
        payload['registeredAt'] as String? ?? '',
      )?.toLocal(),
      occurredAt: event.occurredAt,
      productName: payload['productName'] as String?,
      barcode: payload['barcode'] as String?,
      category: payload['category'] as String?,
    );
  }
}
