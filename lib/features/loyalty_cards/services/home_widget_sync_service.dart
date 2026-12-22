import 'package:clock/clock.dart';
import 'package:foodsavr/features/loyalty_cards/models/home_widget_payload.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/features/loyalty_cards/services/home_widget_bridge.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_card_store.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

/// Synchronizes sanitized loyalty card metadata and offline static EAN-13
/// barcodes to mobile OS home-screen widgets (`AppWidget` / `WidgetKit`).
///
/// Web and desktop builds are unaffected because [HomeWidgetPlatformBridge]
/// reports `isSupported == false` outside Android and iOS.
@LazySingleton()
class HomeWidgetSyncService {
  HomeWidgetSyncService(
    this._logger, {
    @ignoreParam HomeWidgetPlatformBridge? bridge,
    @ignoreParam Clock? clock,
  }) : _bridge = bridge ?? createHomeWidgetPlatformBridge(),
       _clock = clock ?? const Clock();

  final Logger _logger;
  final HomeWidgetPlatformBridge _bridge;
  final Clock _clock;

  bool get isSupported => _bridge.isSupported;

  /// Converts [cards] into a sanitized [HomeWidgetPayload] (retaining only
  /// validated static EAN-13 digits and non-sensitive display metadata) and
  /// updates native widget storage, or clears storage when [cards] is empty.
  Future<void> syncCards(
    List<LoyaltyCardEntry> cards, {
    String? activeCardId,
  }) async {
    if (!_bridge.isSupported) return;
    try {
      if (cards.isEmpty) {
        await _bridge.clearPayload();
        return;
      }
      final payload = HomeWidgetPayload.fromCards(
        cards,
        activeCardId: activeCardId,
        updatedAt: _clock.now().toUtc(),
      );
      await _bridge.writePayload(payload);
    } catch (error, stack) {
      _logger.w(
        'HomeWidgetSync: failed to sync widget payload',
        error: error,
        stackTrace: stack,
      );
    }
  }

  /// Immediately clears all persisted loyalty widget payloads.
  Future<void> clear() async {
    if (!_bridge.isSupported) return;
    try {
      await _bridge.clearPayload();
    } catch (error, stack) {
      _logger.w(
        'HomeWidgetSync: failed to clear widget payload',
        error: error,
        stackTrace: stack,
      );
    }
  }

  /// Clears cached BFF static codes for [sourceId] in [cardStore], reloads the
  /// remaining cards for [ownerId], and immediately re-syncs or clears the
  /// native home-screen widget.
  Future<void> onSourceDisconnected(
    String ownerId,
    String sourceId,
    LoyaltyCardStore cardStore,
  ) async {
    final trimmedOwner = ownerId.trim();
    if (trimmedOwner.isEmpty) {
      await clear();
      return;
    }
    try {
      await cardStore.clearSourceCache(trimmedOwner, sourceId);
      if (!_bridge.isSupported) return;
      final remaining = await cardStore.loadCards(trimmedOwner);
      await syncCards(remaining);
    } catch (error, stack) {
      _logger.w(
        'HomeWidgetSync: failed to update widget after disconnecting $sourceId',
        error: error,
        stackTrace: stack,
      );
    }
  }
}
