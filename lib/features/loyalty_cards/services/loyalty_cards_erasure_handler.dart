import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/portability.dart';
import 'package:foodsavr/features/loyalty_cards/services/home_widget_sync_service.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_card_store.dart';
import 'package:injectable/injectable.dart';

/// Erases an owner's loyalty cards (local store and secure storage) and
/// clears persisted home-screen widget payloads on account deletion.
@Named('loyalty_cards')
@LazySingleton(as: ErasureHandler)
class LoyaltyCardsErasureHandler implements ErasureHandler {
  LoyaltyCardsErasureHandler(this._cardStore, this._homeWidgetSync);

  final LoyaltyCardStore _cardStore;
  final HomeWidgetSyncService _homeWidgetSync;

  @override
  Future<void> erase(OwnerId ownerId) async {
    await _cardStore.clearAllForOwner(ownerId.value);
    try {
      await _homeWidgetSync.clear();
    } catch (_) {
      // Non-fatal: widget cleanup must never block account deletion.
    }
  }
}
