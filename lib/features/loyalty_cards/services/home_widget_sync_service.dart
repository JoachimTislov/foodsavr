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

  final Map<String, HomeWidgetPayload> _cachedPayloadsByOwner = {};
  HomeWidgetPayload? _lastPayload;
  String? _lastPayloadOwnerId;

  bool get isSupported => _bridge.isSupported;

  /// Converts [cards] into a sanitized [HomeWidgetPayload] (retaining only
  /// validated static EAN-13 digits and non-sensitive display metadata) and
  /// updates native widget storage, or clears storage when [cards] is empty.
  Future<void> syncCards(
    List<LoyaltyCardEntry> cards, {
    String? activeCardId,
    String? ownerId,
  }) async {
    if (!_bridge.isSupported) return;
    final trimmedOwner = ownerId?.trim();
    final resolvedOwner = (trimmedOwner != null && trimmedOwner.isNotEmpty)
        ? trimmedOwner
        : null;
    try {
      if (cards.isEmpty) {
        if (resolvedOwner != null) {
          _cachedPayloadsByOwner.remove(resolvedOwner);
          if (_lastPayloadOwnerId == resolvedOwner) {
            _lastPayload = null;
            _lastPayloadOwnerId = null;
          }
        } else {
          _lastPayload = null;
          _lastPayloadOwnerId = null;
        }
        await _bridge.clearPayload();
        return;
      }
      final payload = HomeWidgetPayload.fromCards(
        cards,
        activeCardId: activeCardId,
        updatedAt: _clock.now().toUtc(),
      );
      _lastPayload = payload;
      _lastPayloadOwnerId = resolvedOwner;
      if (resolvedOwner != null) {
        _cachedPayloadsByOwner[resolvedOwner] = payload;
      }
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
    _lastPayload = null;
    _lastPayloadOwnerId = null;
    _cachedPayloadsByOwner.clear();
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
  /// remaining cards for [ownerId] while preserving any other connected
  /// rotating-QR stores from the last synced payload, and immediately re-syncs
  /// or clears the native home-screen widget.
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

      final remainingStored = await cardStore.loadCards(trimmedOwner);
      final retained = _retainedPayloadForOwner(trimmedOwner);
      final normalizedSource = sourceId.trim().toLowerCase();

      final keptConnected = <HomeWidgetCardSnapshot>[
        if (retained != null)
          for (final snapshot in retained.cards)
            if (_isRetainedConnectedSnapshot(snapshot) &&
                !_snapshotMatchesSource(snapshot, sourceId, normalizedSource))
              snapshot,
      ];
      final connectedSources = <String>{
        for (final snapshot in keptConnected)
          if (snapshot.sourceId != null && snapshot.sourceId!.trim().isNotEmpty)
            snapshot.sourceId!.trim().toLowerCase(),
      };

      final mergedSnapshots = <HomeWidgetCardSnapshot>[
        ...keptConnected,
        for (final card in remainingStored)
          if (card.origin != LoyaltyCardOrigin.manualStatic &&
              !(card.origin == LoyaltyCardOrigin.bffCachedStatic &&
                  connectedSources.contains(
                    card.sourceId.trim().toLowerCase(),
                  )))
            HomeWidgetCardSnapshot.fromLoyaltyCard(card),
      ];

      if (mergedSnapshots.isEmpty) {
        _cachedPayloadsByOwner.remove(trimmedOwner);
        if (_lastPayloadOwnerId == trimmedOwner ||
            _lastPayloadOwnerId == null) {
          _lastPayload = null;
          _lastPayloadOwnerId = null;
        }
        await _bridge.clearPayload();
        return;
      }

      final previousActiveId = retained?.activeCardId;
      final resolvedActiveId =
          previousActiveId != null &&
              mergedSnapshots.any((c) => c.cardId == previousActiveId)
          ? previousActiveId
          : mergedSnapshots.first.cardId;

      final payload = HomeWidgetPayload(
        schemaVersion: HomeWidgetPayload.currentSchemaVersion,
        activeCardId: resolvedActiveId,
        cards: List<HomeWidgetCardSnapshot>.unmodifiable(mergedSnapshots),
        updatedAt: _clock.now().toUtc(),
      );
      _cachedPayloadsByOwner[trimmedOwner] = payload;
      _lastPayload = payload;
      _lastPayloadOwnerId = trimmedOwner;
      await _bridge.writePayload(payload);
    } catch (error, stack) {
      _logger.w(
        'HomeWidgetSync: failed to update widget after disconnecting $sourceId',
        error: error,
        stackTrace: stack,
      );
    }
  }

  HomeWidgetPayload? _retainedPayloadForOwner(String ownerId) {
    final perOwner = _cachedPayloadsByOwner[ownerId];
    if (perOwner != null) return perOwner;
    if (_lastPayload != null &&
        (_lastPayloadOwnerId == null || _lastPayloadOwnerId == ownerId)) {
      return _lastPayload;
    }
    return null;
  }

  static bool _isRetainedConnectedSnapshot(HomeWidgetCardSnapshot snapshot) =>
      snapshot.isRotatingQr || snapshot.cardId.startsWith('bff:');

  static bool _snapshotMatchesSource(
    HomeWidgetCardSnapshot snapshot,
    String rawSourceId,
    String normalizedSourceId,
  ) {
    final snapshotSource = snapshot.sourceId?.trim().toLowerCase();
    if (snapshotSource != null && snapshotSource == normalizedSourceId) {
      return true;
    }
    return snapshot.cardId == 'bff:$rawSourceId' ||
        snapshot.cardId == 'bff_static:$rawSourceId';
  }
}
