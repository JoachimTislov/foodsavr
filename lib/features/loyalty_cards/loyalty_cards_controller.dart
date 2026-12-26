import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/features/loyalty_cards/services/home_widget_sync_service.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_card_store.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/credential_storage_mode.dart';
import 'package:foodsavr/features/third_party_integration/services/credential_storage_preferences.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_capabilities_cache.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

/// Reactive view state for the unified checkout loyalty cards view.
///
/// Combines cached BFF static codes, connected rotating QR loyalty codes,
/// live TTL countdown + proactive pre-expiry refresh, and
/// [IntegrationAvailabilityEvaluator] quarantine gating. Loading erases leftover
/// manual static cards from device storage and does not present them.
@injectable
class LoyaltyCardsController extends ChangeNotifier {
  LoyaltyCardsController(
    this._authService,
    this._store,
    this._bffClient,
    this._availabilityEvaluator,
    this._adapterRegistry,
    this._logger, {
    HomeWidgetSyncService? homeWidgetSync,
    IntegrationCapabilitiesCache? capabilitiesCache,
    FeatureModuleResolver? modules,
    CredentialStoragePreferences? storagePreferences,
    @ignoreParam Clock? clock,
    @ignoreParam Duration refreshLeadTime = const Duration(seconds: 15),
    @ignoreParam bool? isModuleEnabledOverride,
    @ignoreParam bool? storePurchaseSyncEnabledOverride,
    @ignoreParam bool? isWebOverride,
  }) : _homeWidgetSync = homeWidgetSync,
       _capabilitiesCache = capabilitiesCache,
       _modules = modules,
       _storagePreferences = storagePreferences,
       _clock = clock ?? const Clock(),
       _refreshLeadTime = refreshLeadTime,
       _isModuleEnabledOverride = isModuleEnabledOverride,
       _storePurchaseSyncEnabledOverride = storePurchaseSyncEnabledOverride,
       _isWebOverride = isWebOverride;

  final IAuthService _authService;
  final LoyaltyCardStore _store;
  final IIntegrationBffClient _bffClient;
  final IntegrationAvailabilityEvaluator _availabilityEvaluator;
  final SourceAdapterRegistry _adapterRegistry;
  final Logger _logger;
  final HomeWidgetSyncService? _homeWidgetSync;
  final IntegrationCapabilitiesCache? _capabilitiesCache;
  final FeatureModuleResolver? _modules;
  final CredentialStoragePreferences? _storagePreferences;
  final Clock _clock;
  final Duration _refreshLeadTime;
  final bool? _isModuleEnabledOverride;
  final bool? _storePurchaseSyncEnabledOverride;
  final bool? _isWebOverride;

  bool get _isLoyaltyModuleEnabled =>
      _isModuleEnabledOverride ??
      (_modules?.isEnabled(FeatureModuleIds.loyaltyCards) ?? true);

  bool get _isStorePurchaseSyncEnabled =>
      _storePurchaseSyncEnabledOverride ??
      (_modules?.isEnabled(FeatureModuleIds.storePurchaseSync) ?? true);

  bool get _isWebPlatform => _isWebOverride ?? kIsWeb;

  Future<bool> _canCallBff(String? ownerId) async {
    if (ownerId == null || ownerId.isEmpty) return false;
    if (!_bffClient.isConfigured || !_isStorePurchaseSyncEnabled) return false;
    if (_isWebPlatform) return true;
    final prefs = _storagePreferences;
    if (prefs == null) return true;
    return (await prefs.getStorageMode(ownerId)) ==
        CredentialStorageMode.serverBff;
  }

  List<LoyaltyCardEntry> _cards = const [];
  String? _activeCardId;
  LoyaltyCodePayload? _activeCode;
  DateTime? _activeCodeFetchedAt;
  Duration? _remaining;
  LoyaltyCodeMode _selectedMode = LoyaltyCodeMode.bonusId;
  CapabilitiesSnapshot? _capabilities;

  bool _isLoading = false;
  bool _loadingCode = false;
  String? _codeError;
  bool _isOfflineError = false;
  bool _isCapabilityUnavailable = false;
  bool _isShowingCachedStaticFallback = false;
  EffectiveCapabilityDecision? _activeRotatingQrDecision;
  EffectiveCapabilityDecision? _activeStaticDecision;

  Timer? _countdownTimer;
  bool _autoRefreshAttemptedForCurrentCode = false;
  int _fetchGeneration = 0;
  int _loadGeneration = 0;
  bool _disposed = false;

  bool get isLoading => _isLoading;
  List<LoyaltyCardEntry> get cards => _cards;
  String? get activeCardId => _activeCardId;
  LoyaltyCardEntry? get activeCard {
    final id = _activeCardId;
    if (id == null) return null;
    for (final card in _cards) {
      if (card.id == id) return card;
    }
    return null;
  }

  LoyaltyCodePayload? get activeCode => _activeCode;
  Duration? get remaining => _remaining;
  bool get loadingCode => _loadingCode;
  String? get codeError => _codeError;
  bool get isOfflineError => _isOfflineError;
  bool get isCapabilityUnavailable => _isCapabilityUnavailable;
  bool get isShowingCachedStaticFallback => _isShowingCachedStaticFallback;
  LoyaltyCodeMode get selectedMode => _selectedMode;
  CapabilitiesSnapshot? get capabilitiesSnapshot => _capabilities;
  EffectiveCapabilityDecision? get activeRotatingQrDecision =>
      _activeRotatingQrDecision;
  EffectiveCapabilityDecision? get activeStaticDecision =>
      _activeStaticDecision;
  bool get isDisposed => _disposed;

  List<WalletPassLink> get activeWalletPasses =>
      _activeCode?.walletPasses ?? const [];

  List<LoyaltyCodeMode> get availableModes {
    final card = activeCard;
    if (card == null) return const [];
    if (!card.supportsRotatingQr) {
      if (card.supportedModes.isNotEmpty) return card.supportedModes;
      return [card.staticPayload?.mode ?? LoyaltyCodeMode.staticOffline];
    }
    final code = _activeCode;
    if (code != null &&
        code.sourceId == card.sourceId &&
        code.isStatic &&
        code.mode != LoyaltyCodeMode.bonusId &&
        code.mode != LoyaltyCodeMode.payment) {
      return [code.mode];
    }
    if (card.supportedModes.isNotEmpty) return card.supportedModes;
    return const [LoyaltyCodeMode.bonusId, LoyaltyCodeMode.payment];
  }

  /// Fractional remaining lifetime (`0.0..1.0`) for an expiring QR code.
  double? get remainingProgress {
    final code = _activeCode;
    final rem = _remaining;
    if (code == null || rem == null || code.expiresAt == null) return null;
    final totalSeconds = _resolveTotalTtlSeconds(code);
    if (totalSeconds <= 0) return 0;
    return (rem.inMilliseconds / (totalSeconds * 1000)).clamp(0.0, 1.0);
  }

  int _resolveTotalTtlSeconds(LoyaltyCodePayload code) {
    if (code.ttlSeconds != null && code.ttlSeconds! > 0) {
      return code.ttlSeconds!;
    }
    final start = code.fetchedAt ?? _activeCodeFetchedAt;
    if (start != null && code.expiresAt != null) {
      final diff = code.expiresAt!.toUtc().difference(start.toUtc()).inSeconds;
      if (diff > 0) return diff;
    }
    return 60;
  }

  /// Loads saved local static cards, cached BFF static codes, connected BFF
  /// chains, and capability quarantine state.
  Future<void> load({String? initialSourceId, String? initialCardId}) async {
    if (_disposed) return;
    final generation = ++_loadGeneration;
    final ownerId = _authService.getUserId();
    _isLoading = true;
    _notify();

    var storedCards = const <LoyaltyCardEntry>[];
    if (ownerId != null && ownerId.isNotEmpty) {
      try {
        storedCards = await _store.loadCards(ownerId);
      } catch (error, stack) {
        _logger.w(
          'LoyaltyCards: failed to load stored cards',
          error: error,
          stackTrace: stack,
        );
      }
      if (_disposed ||
          generation != _loadGeneration ||
          _authService.getUserId() != ownerId) {
        return;
      }
    }

    List<BffConnectionStatus> bffConnections = const [];
    CapabilitiesSnapshot? capabilities = _capabilitiesCache?.current;

    if (await _canCallBff(ownerId)) {
      if (_disposed ||
          generation != _loadGeneration ||
          _authService.getUserId() != ownerId) {
        return;
      }
      final results = await Future.wait([
        _safeListConnections(),
        _safeFetchCapabilities(),
      ]);
      if (_disposed ||
          generation != _loadGeneration ||
          _authService.getUserId() != ownerId) {
        return;
      }
      bffConnections = results[0] as List<BffConnectionStatus>;
      capabilities = results[1] as CapabilitiesSnapshot? ?? capabilities;
    }

    _capabilities = capabilities;
    _cards = _mergeCards(storedCards, bffConnections, capabilities);

    if (initialCardId != null &&
        initialCardId.trim().isNotEmpty &&
        _selectCardInternal(initialCardId.trim())) {
      // Selected exact card from deep link.
    } else if (initialSourceId != null && initialSourceId.trim().isNotEmpty) {
      _selectSourceInternal(initialSourceId.trim());
    } else if (_activeCardId != null &&
        _cards.any((card) => card.id == _activeCardId)) {
      // Keep current selection.
    } else if (_cards.isNotEmpty) {
      _setActiveCard(_cards.first);
    } else {
      _stopCountdownTimer();
      _fetchGeneration++;
      _activeCardId = null;
      _activeCode = null;
      _activeCodeFetchedAt = null;
      _remaining = null;
      _codeError = null;
      _isOfflineError = false;
      _isCapabilityUnavailable = false;
      _isShowingCachedStaticFallback = false;
      _loadingCode = false;
      _autoRefreshAttemptedForCurrentCode = false;
      _activeRotatingQrDecision = null;
      _activeStaticDecision = null;
    }

    _isLoading = false;
    _notify();
    await _syncHomeWidget();

    await _activateSelectedCard();
  }

  Future<List<BffConnectionStatus>> _safeListConnections() async {
    try {
      return await _bffClient.listConnections();
    } catch (error, stack) {
      _logger.w(
        'LoyaltyCards: failed to list BFF connections',
        error: error,
        stackTrace: stack,
      );
      return const [];
    }
  }

  Future<CapabilitiesSnapshot?> _safeFetchCapabilities() async {
    try {
      final snapshot = await _bffClient.fetchCapabilities();
      _capabilitiesCache?.update(snapshot);
      return snapshot;
    } catch (error, stack) {
      _logger.w(
        'LoyaltyCards: failed to fetch BFF capabilities',
        error: error,
        stackTrace: stack,
      );
      return null;
    }
  }

  List<LoyaltyCardEntry> _mergeCards(
    List<LoyaltyCardEntry> storedCards,
    List<BffConnectionStatus> connections,
    CapabilitiesSnapshot? capabilities,
  ) {
    final cachedStaticBySource = <String, LoyaltyCardEntry>{};

    for (final card in storedCards) {
      if (card.origin == LoyaltyCardOrigin.bffCachedStatic) {
        cachedStaticBySource[card.sourceId] = card;
      }
    }

    final merged = <LoyaltyCardEntry>[];
    final connectedSources = <String>{};
    final isModuleEnabled = _isLoyaltyModuleEnabled;

    for (final conn in connections) {
      final supportsLoyalty =
          conn.capabilities.isEmpty ||
          conn.capabilities.contains(SourceCapability.loyaltyCode);
      if (conn.state != BffConnectionState.connected || !supportsLoyalty) {
        continue;
      }
      connectedSources.add(conn.sourceId);
      final cached = cachedStaticBySource[conn.sourceId];
      final adapterName = _adapterRegistry.byId(conn.sourceId)?.displayName;
      final chainName =
          adapterName ?? cached?.chainName ?? _fallbackChainName(conn.sourceId);

      final rotatingDecision = _availabilityEvaluator.evaluate(
        sourceId: conn.sourceId,
        capability: IntegrationCapabilityKey.loyaltyRotatingQr,
        snapshot: capabilities,
        isRemoteConfigModuleEnabled: isModuleEnabled,
        isAlreadyConnected: true,
        hasCachedStaticBarcode: cached?.staticPayload != null,
      );
      final supportsRotatingQr = !rotatingDecision.showTemporarilyUnavailable;
      final supportedModes = supportsRotatingQr
          ? const [LoyaltyCodeMode.bonusId, LoyaltyCodeMode.payment]
          : <LoyaltyCodeMode>[
              cached?.staticPayload?.mode ?? LoyaltyCodeMode.staticOffline,
            ];

      merged.add(
        LoyaltyCardEntry(
          id: 'bff:${conn.sourceId}',
          sourceId: conn.sourceId,
          chainName: chainName,
          origin: LoyaltyCardOrigin.bffConnected,
          staticPayload: cached?.staticPayload,
          supportsRotatingQr: supportsRotatingQr,
          supportedModes: supportedModes,
          updatedAt: conn.updatedAt ?? _clock.now().toUtc(),
        ),
      );
    }

    // Keep cached static BFF entries even when BFF is offline/unconfigured or
    // disconnected so cached offline barcodes still work at checkout.
    for (final cached in cachedStaticBySource.values) {
      if (!connectedSources.contains(cached.sourceId)) {
        merged.add(cached);
      }
    }

    return List.unmodifiable(merged);
  }

  static String _fallbackChainName(String sourceId) {
    if (sourceId.isEmpty) return sourceId;
    return switch (sourceId.toLowerCase()) {
      'rema' => 'Rema 1000',
      'coop' => 'Coop',
      'trumf' => 'Trumf',
      _ => sourceId[0].toUpperCase() + sourceId.substring(1),
    };
  }

  /// Selects a card by its [cardId].
  Future<void> selectCard(String cardId) async {
    if (_disposed || _activeCardId == cardId) return;
    if (!_selectCardInternal(cardId)) return;

    _notify();
    await _syncHomeWidget();
    await _activateSelectedCard();
  }

  /// Selects the preferred card for [sourceId] (used by `/cards?source=<id>`).
  Future<void> selectSource(String sourceId) async {
    if (_disposed) return;
    if (_selectSourceInternal(sourceId)) {
      _notify();
      await _syncHomeWidget();
      await _activateSelectedCard();
    }
  }

  bool _selectCardInternal(String cardId) {
    final target = _cards.where((c) => c.id == cardId).firstOrNull;
    if (target == null) return false;
    _setActiveCard(target);
    return true;
  }

  bool _selectSourceInternal(String sourceId) {
    final normalized = sourceId.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    final matches = _cards
        .where((c) => c.sourceId.toLowerCase() == normalized)
        .toList();
    if (matches.isEmpty) return false;

    final preferred = matches.firstWhere(
      (c) => c.origin == LoyaltyCardOrigin.bffConnected,
      orElse: () => matches.first,
    );
    _setActiveCard(preferred);
    return true;
  }

  void _setActiveCard(LoyaltyCardEntry card) {
    _stopCountdownTimer();
    _fetchGeneration++;
    _activeCardId = card.id;
    _activeCode = null;
    _activeCodeFetchedAt = null;
    _remaining = null;
    _codeError = null;
    _isOfflineError = false;
    _isCapabilityUnavailable = false;
    _isShowingCachedStaticFallback = false;
    _loadingCode = false;
    _autoRefreshAttemptedForCurrentCode = false;
    _activeRotatingQrDecision = null;
    _activeStaticDecision = null;

    if (card.supportsRotatingQr) {
      if (_selectedMode == LoyaltyCodeMode.staticOffline ||
          !card.supportedModes.contains(_selectedMode)) {
        _selectedMode = card.supportedModes.isNotEmpty
            ? card.supportedModes.first
            : LoyaltyCodeMode.bonusId;
      }
    } else {
      _selectedMode = card.staticPayload?.mode ?? LoyaltyCodeMode.staticOffline;
    }
  }

  /// Switches the requested loyalty code [mode] (e.g. `bonusId` <-> `payment`)
  /// and refreshes the active code.
  Future<void> selectMode(LoyaltyCodeMode mode) async {
    if (_disposed || _selectedMode == mode) return;
    _selectedMode = mode;
    _autoRefreshAttemptedForCurrentCode = false;
    _notify();
    await _activateSelectedCard(forceNetworkRefresh: true);
  }

  /// Explicitly refreshes the active loyalty code from the BFF.
  Future<void> refreshActiveCode() async {
    if (_disposed) return;
    _autoRefreshAttemptedForCurrentCode = false;
    await _activateSelectedCard(forceNetworkRefresh: true);
  }

  LoyaltyCodePayload? _staticFallbackFor(LoyaltyCardEntry card) {
    if (card.staticPayload != null) return card.staticPayload;
    for (final candidate in _cards) {
      if (candidate.sourceId == card.sourceId &&
          candidate.staticPayload != null) {
        return candidate.staticPayload;
      }
    }
    return null;
  }

  Future<void> _activateSelectedCard({bool forceNetworkRefresh = false}) async {
    if (_disposed) return;
    final card = activeCard;
    if (card == null) {
      _stopCountdownTimer();
      _activeCode = null;
      _remaining = null;
      _notify();
      return;
    }

    final isModuleEnabled = _isLoyaltyModuleEnabled;
    final fallbackStatic = _staticFallbackFor(card);

    final rotatingDecision = _availabilityEvaluator.evaluate(
      sourceId: card.sourceId,
      capability: IntegrationCapabilityKey.loyaltyRotatingQr,
      snapshot: _capabilities,
      isRemoteConfigModuleEnabled: isModuleEnabled,
      isAlreadyConnected: card.isBffBacked,
      hasCachedStaticBarcode: fallbackStatic != null,
    );
    final staticDecision = _availabilityEvaluator.evaluate(
      sourceId: card.sourceId,
      capability: IntegrationCapabilityKey.loyaltyStatic,
      snapshot: _capabilities,
      isRemoteConfigModuleEnabled: isModuleEnabled,
      isAlreadyConnected: card.isBffBacked,
      hasCachedStaticBarcode: fallbackStatic != null,
    );
    _activeRotatingQrDecision = rotatingDecision;
    _activeStaticDecision = staticDecision;

    if (!card.isBffBacked) {
      _stopCountdownTimer();
      _loadingCode = false;
      _codeError = null;
      _isOfflineError = false;
      _isShowingCachedStaticFallback = false;
      if (!isModuleEnabled) {
        _isCapabilityUnavailable = true;
        _activeCode = null;
      } else {
        _isCapabilityUnavailable = false;
        _activeCode = fallbackStatic;
      }
      _remaining = null;
      _notify();
      return;
    }

    if (card.origin == LoyaltyCardOrigin.bffCachedStatic) {
      _stopCountdownTimer();
      _loadingCode = false;
      _codeError = null;
      _isOfflineError = false;
      if (!isModuleEnabled ||
          (staticDecision.showTemporarilyUnavailable &&
              !staticDecision.canUseCachedStaticBarcode)) {
        _isCapabilityUnavailable = true;
        _isShowingCachedStaticFallback = false;
        _activeCode = null;
      } else if (staticDecision.showTemporarilyUnavailable &&
          fallbackStatic != null) {
        _isCapabilityUnavailable = true;
        _isShowingCachedStaticFallback = true;
        _activeCode = fallbackStatic;
      } else {
        _isCapabilityUnavailable = false;
        _isShowingCachedStaticFallback = false;
        _activeCode = fallbackStatic;
      }
      _remaining = null;
      _notify();
      return;
    }

    if (!isModuleEnabled) {
      _stopCountdownTimer();
      _loadingCode = false;
      _codeError = null;
      _isOfflineError = false;
      _isCapabilityUnavailable = true;
      _isShowingCachedStaticFallback = false;
      _activeCode = null;
      _remaining = null;
      _notify();
      return;
    }

    if (!card.supportsRotatingQr ||
        rotatingDecision.showTemporarilyUnavailable) {
      if (fallbackStatic != null && !forceNetworkRefresh) {
        _stopCountdownTimer();
        _loadingCode = false;
        _codeError = null;
        _isOfflineError = false;
        if (staticDecision.showTemporarilyUnavailable &&
            !staticDecision.canUseCachedStaticBarcode) {
          _isCapabilityUnavailable = true;
          _isShowingCachedStaticFallback = false;
          _activeCode = null;
        } else if (rotatingDecision.availability ==
                CapabilityAvailability.quarantined ||
            staticDecision.showTemporarilyUnavailable) {
          _isCapabilityUnavailable = true;
          _isShowingCachedStaticFallback = true;
          _activeCode = fallbackStatic;
        } else {
          _isCapabilityUnavailable = false;
          _isShowingCachedStaticFallback = false;
          _activeCode = fallbackStatic;
        }
        _remaining = null;
        _notify();
        return;
      }

      if (!staticDecision.showTemporarilyUnavailable) {
        _isCapabilityUnavailable = false;
        await _fetchLoyaltyCode(
          card,
          mode: LoyaltyCodeMode.staticOffline,
          fallbackStatic: fallbackStatic,
        );
        return;
      }

      _stopCountdownTimer();
      _loadingCode = false;
      _codeError = null;
      _isOfflineError = false;
      _isCapabilityUnavailable = true;
      if (staticDecision.canUseCachedStaticBarcode && fallbackStatic != null) {
        _activeCode = fallbackStatic;
        _isShowingCachedStaticFallback = true;
      } else {
        _activeCode = null;
        _isShowingCachedStaticFallback = false;
      }
      _remaining = null;
      _notify();
      return;
    }

    if (_selectedMode == LoyaltyCodeMode.staticOffline &&
        fallbackStatic != null &&
        !forceNetworkRefresh) {
      _stopCountdownTimer();
      _loadingCode = false;
      _codeError = null;
      _isOfflineError = false;
      _isCapabilityUnavailable = false;
      _isShowingCachedStaticFallback = true;
      _activeCode = fallbackStatic;
      _remaining = null;
      _notify();
      return;
    }

    _isCapabilityUnavailable = false;
    final now = _clock.now().toUtc();
    final current = _activeCode;
    if (!forceNetworkRefresh &&
        current != null &&
        current.sourceId == card.sourceId &&
        current.mode == _selectedMode &&
        !current.isStatic &&
        !current.isExpiredAt(now)) {
      _remaining = current.remainingAt(now);
      _startCountdownTimer();
      _notify();
      return;
    }

    await _fetchLoyaltyCode(
      card,
      mode: _selectedMode,
      fallbackStatic: fallbackStatic,
    );
  }

  Future<void> _fetchLoyaltyCode(
    LoyaltyCardEntry card, {
    required LoyaltyCodeMode mode,
    LoyaltyCodePayload? fallbackStatic,
  }) async {
    final requestToken = ++_fetchGeneration;
    final loadGeneration = _loadGeneration;
    final ownerId = _authService.getUserId();
    if (!await _canCallBff(ownerId)) {
      if (_disposed ||
          requestToken != _fetchGeneration ||
          loadGeneration != _loadGeneration) {
        return;
      }
      _loadingCode = false;
      _codeError = null;
      _isOfflineError = false;
      _isCapabilityUnavailable = true;
      _activeCode = fallbackStatic;
      _isShowingCachedStaticFallback = fallbackStatic != null;
      _remaining = null;
      _notify();
      return;
    }
    _loadingCode = true;
    _codeError = null;
    _isOfflineError = false;
    _notify();

    try {
      final payload = await _bffClient.fetchLoyaltyCode(
        card.sourceId,
        mode: mode,
      );
      if (_disposed ||
          requestToken != _fetchGeneration ||
          loadGeneration != _loadGeneration ||
          _authService.getUserId() != ownerId ||
          _activeCardId != card.id) {
        return;
      }

      _loadingCode = false;
      _codeError = null;
      _isOfflineError = false;
      _isCapabilityUnavailable = false;
      _isShowingCachedStaticFallback = false;
      _autoRefreshAttemptedForCurrentCode = false;
      _activeCode = payload;
      _activeCodeFetchedAt = payload.fetchedAt ?? _clock.now().toUtc();

      if (payload.isStatic) {
        _stopCountdownTimer();
        _remaining = null;
        await _persistStaticPayload(
          card,
          payload,
          loadGeneration: loadGeneration,
          ownerId: ownerId,
        );
      } else {
        _remaining = payload.remainingAt(_clock.now().toUtc());
        _startCountdownTimer();
      }
      _notify();
    } on SourceException catch (error, stack) {
      _logger.w(
        'LoyaltyCards: failed to fetch loyalty code for ${card.sourceId}',
        error: error,
        stackTrace: stack,
      );
      if (_disposed ||
          requestToken != _fetchGeneration ||
          loadGeneration != _loadGeneration ||
          _authService.getUserId() != ownerId ||
          _activeCardId != card.id) {
        return;
      }
      _handleFetchFailure(
        error.message ?? error.kind.name,
        isOffline:
            error.kind == SourceErrorKind.unavailable ||
            error.kind == SourceErrorKind.rateLimited,
        fallbackStatic: fallbackStatic,
      );
    } catch (error, stack) {
      _logger.w(
        'LoyaltyCards: unexpected error fetching code for ${card.sourceId}',
        error: error,
        stackTrace: stack,
      );
      if (_disposed ||
          requestToken != _fetchGeneration ||
          loadGeneration != _loadGeneration ||
          _authService.getUserId() != ownerId ||
          _activeCardId != card.id) {
        return;
      }
      _handleFetchFailure(
        error.toString(),
        isOffline: true,
        fallbackStatic: fallbackStatic,
      );
    }
  }

  void _handleFetchFailure(
    String message, {
    required bool isOffline,
    LoyaltyCodePayload? fallbackStatic,
  }) {
    _loadingCode = false;
    _codeError = message;
    _isOfflineError = isOffline;
    if (fallbackStatic != null) {
      _stopCountdownTimer();
      _activeCode = fallbackStatic;
      _remaining = null;
      _isShowingCachedStaticFallback = true;
    } else if (_activeCode == null ||
        _activeCode!.isExpiredAt(_clock.now().toUtc())) {
      _stopCountdownTimer();
      _activeCode = null;
      _remaining = null;
      _isShowingCachedStaticFallback = false;
    }
    _notify();
  }

  Future<void> _persistStaticPayload(
    LoyaltyCardEntry card,
    LoyaltyCodePayload payload, {
    required int loadGeneration,
    required String? ownerId,
  }) async {
    if (ownerId == null || ownerId.isEmpty) return;
    await _store.cacheStaticCode(
      ownerId,
      card.sourceId,
      card.chainName,
      payload,
    );
    if (_disposed ||
        loadGeneration != _loadGeneration ||
        _authService.getUserId() != ownerId) {
      return;
    }
    final isStaticOnlyPayload =
        payload.mode != LoyaltyCodeMode.bonusId &&
        payload.mode != LoyaltyCodeMode.payment;
    if (isStaticOnlyPayload) {
      _selectedMode = payload.mode;
    }
    _cards = [
      for (final existing in _cards)
        if (existing.id == card.id)
          existing.copyWith(
            staticPayload: payload,
            supportsRotatingQr: isStaticOnlyPayload
                ? false
                : existing.supportsRotatingQr,
            supportedModes: isStaticOnlyPayload
                ? [payload.mode]
                : existing.supportedModes,
            updatedAt: _clock.now(),
          )
        else
          existing,
    ];
    await _syncHomeWidget();
  }

  void _startCountdownTimer() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _onTick(),
    );
  }

  void _stopCountdownTimer() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
  }

  void _onTick() {
    if (_disposed) {
      _stopCountdownTimer();
      return;
    }
    final code = _activeCode;
    final card = activeCard;
    if (code == null || card == null || code.expiresAt == null) {
      _stopCountdownTimer();
      return;
    }

    final now = _clock.now().toUtc();
    final rem = code.remainingAt(now)!;
    _remaining = rem;
    _notify();

    final canAutoRefresh =
        code.refreshable &&
        rem <= _refreshLeadTime &&
        !_loadingCode &&
        !_autoRefreshAttemptedForCurrentCode &&
        !(_activeRotatingQrDecision?.pauseAutoRetries ?? false);
    if (canAutoRefresh) {
      _autoRefreshAttemptedForCurrentCode = true;
      unawaited(
        _fetchLoyaltyCode(
          card,
          mode: _selectedMode,
          fallbackStatic: _staticFallbackFor(card),
        ),
      );
      return;
    }
    if (rem == Duration.zero && !_loadingCode) {
      _stopCountdownTimer();
    }
  }

  /// Deletes a saved loyalty card by [cardId].
  Future<void> deleteCard(String cardId) async {
    final ownerId = _requireOwnerId();
    try {
      await _store.deleteCard(ownerId, cardId);
    } catch (error, stack) {
      _logger.e(
        'LoyaltyCards: failed to delete loyalty card',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
    if (_disposed) return;

    _cards = List.unmodifiable(
      _cards.where((card) => card.id != cardId).toList(),
    );
    if (_activeCardId == cardId) {
      if (_cards.isNotEmpty) {
        _setActiveCard(_cards.first);
      } else {
        _activeCardId = null;
        _activeCode = null;
        _remaining = null;
        _codeError = null;
        _isOfflineError = false;
        _isCapabilityUnavailable = false;
        _isShowingCachedStaticFallback = false;
      }
      _notify();
      await _syncHomeWidget();
      await _activateSelectedCard();
    } else {
      _notify();
      await _syncHomeWidget();
    }
  }

  Future<void> _syncHomeWidget() async {
    if (_disposed) return;
    await _homeWidgetSync?.syncCards(
      _cards,
      activeCardId: _activeCardId,
      ownerId: _authService.getUserId(),
    );
  }

  String _requireOwnerId() {
    final ownerId = _authService.getUserId();
    if (ownerId == null || ownerId.trim().isEmpty) {
      throw StateError('Cannot modify loyalty cards without a signed-in user');
    }
    return ownerId;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _stopCountdownTimer();
    super.dispose();
  }
}
