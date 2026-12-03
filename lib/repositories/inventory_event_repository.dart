import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../interfaces/i_inventory_event_repository.dart';
import '../models/inventory_command.dart';

/// Reads `owners/{uid}/rawEvents`, skipping imports and malformed documents.
@LazySingleton(as: IInventoryEventRepository)
class InventoryEventRepository implements IInventoryEventRepository {
  final FirebaseFirestore _firestore;

  InventoryEventRepository(this._firestore);

  @override
  Future<List<InventoryCommand>> listSince(
    String userId,
    DateTime since,
  ) async {
    // A range on one field needs no composite index; the source is filtered
    // here.
    final snapshot = await _firestore
        .collection('owners')
        .doc(userId)
        .collection('rawEvents')
        .where('occurredAt', isGreaterThanOrEqualTo: Timestamp.fromDate(since))
        .get();
    return [for (final doc in snapshot.docs) ?_parse(doc.data())];
  }

  InventoryCommand? _parse(Map<String, dynamic> data) {
    if (data['source'] != 'userCommand') return null;
    if (data case {
      'externalId': final String externalId,
      'occurredAt': final Timestamp occurredAt,
      'payload': {
        'type': final String typeName,
        'productId': final String productId,
        'quantity': final int quantity,
      },
    }) {
      final type = InventoryCommandType.values.asNameMap()[typeName];
      if (type == null) return null;
      final payload = data['payload'] as Map;
      String? text(String key) => switch (payload[key]) {
        final String value => value,
        _ => null,
      };
      return InventoryCommand(
        externalId: externalId,
        type: type,
        productId: productId,
        quantity: quantity,
        occurredAt: occurredAt.toDate(),
        category: text('category'),
        dismissesEventId: text('dismissesEventId'),
      );
    }
    return null;
  }
}
