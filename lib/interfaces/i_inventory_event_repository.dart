import '../models/inventory_command.dart';

/// Read access to the user commands in the event inbox (ADR 0005).
abstract class IInventoryEventRepository {
  /// The commands of [userId] that occurred at or after [since].
  Future<List<InventoryCommand>> listSince(String userId, DateTime since);
}
