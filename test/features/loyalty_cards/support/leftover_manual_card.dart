import 'dart:convert';

import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

/// Writes leftover `manualStatic` records the way parked cards used to persist.
Future<void> seedLeftoverManualCards(
  LocalKeyValueStore store,
  String ownerId,
  List<LoyaltyCardEntry> cards,
) {
  return store
      .scopeForOwner('loyalty_cards', OwnerId(ownerId))
      .setString(
        'cards',
        jsonEncode([for (final card in cards) card.toJson()]),
      );
}

LoyaltyCardEntry leftoverManualCard({
  required String id,
  required String sourceId,
  required String chainName,
  required String ean13,
}) {
  return LoyaltyCardEntry(
    id: id,
    sourceId: sourceId,
    chainName: chainName,
    origin: LoyaltyCardOrigin.manualStatic,
    staticPayload: LoyaltyCodePayload(
      sourceId: sourceId,
      chainName: chainName,
      format: LoyaltyCodeFormat.ean13,
      value: ean13,
      mode: LoyaltyCodeMode.staticOffline,
    ),
    supportsRotatingQr: false,
    supportedModes: const [LoyaltyCodeMode.staticOffline],
    updatedAt: DateTime.utc(2026, 12, 22),
  );
}
