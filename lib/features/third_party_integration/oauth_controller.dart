import 'package:flutter/foundation.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/features/loyalty_cards/services/home_widget_sync_service.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_card_store.dart';
import 'package:foodsavr/features/third_party_integration/adapters/oauth_source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/credential_storage_mode.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/services/credential_storage_preferences.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'interfaces/i_integration_bff_client.dart';
import 'interfaces/i_oauth_service.dart';
import 'interfaces/source_adapter.dart';
import 'oauth_util.dart';
import 'services/integration_availability_evaluator.dart';
import 'services/integration_capabilities_cache.dart';
import 'services/source_adapter_registry.dart';

/// The connection list's state. Sources are known by their adapter id.
@injectable
class OAuthController extends ChangeNotifier {
  OAuthController(
    this._oauthService,
    this._logger, {
    SourceAdapterRegistry? sources,
    IIntegrationBffClient? bffClient,
    IntegrationAvailabilityEvaluator? availabilityEvaluator,
    IntegrationCapabilitiesCache? capabilitiesCache,
    CredentialStoragePreferences? storagePreferences,
    LoyaltyCardStore? loyaltyCardStore,
    HomeWidgetSyncService? homeWidgetSync,
    FeatureModuleResolver? modules,
    @ignoreParam bool? isWebOverride,
    @ignoreParam bool? storePurchaseSyncEnabledOverride,
    @ignoreParam Future<void> Function(String sourceId)? onSourceDisconnected,
  }) : sources = sources ?? SourceAdapterRegistry.connectable(_oauthService),
       _bffClient = bffClient,
       _availabilityEvaluator =
           availabilityEvaluator ?? const IntegrationAvailabilityEvaluator(),
       _capabilitiesCache = capabilitiesCache,
       _storagePreferences = storagePreferences,
       _loyaltyCardStore = loyaltyCardStore,
       _homeWidgetSync = homeWidgetSync,
       _modules = modules,
       _isWebOverride = isWebOverride,
       _storePurchaseSyncEnabledOverride = storePurchaseSyncEnabledOverride,
       _onSourceDisconnected = onSourceDisconnected {
    _modules?.addListener(_onModulesChanged);
  }

  final IOAuthService _oauthService;
  final Logger _logger;
  final IIntegrationBffClient? _bffClient;
  final IntegrationAvailabilityEvaluator _availabilityEvaluator;
  final IntegrationCapabilitiesCache? _capabilitiesCache;
  final CredentialStoragePreferences? _storagePreferences;
  final LoyaltyCardStore? _loyaltyCardStore;
  final HomeWidgetSyncService? _homeWidgetSync;
  final FeatureModuleResolver? _modules;
  final bool? _isWebOverride;
  final bool? _storePurchaseSyncEnabledOverride;
  final Future<void> Function(String sourceId)? _onSourceDisconnected;

  /// The registered sources; the list shows the offered ones in this order.
  final SourceAdapterRegistry sources;

  bool get isBffConfigured => _bffClient?.isConfigured ?? false;

  CapabilitiesSnapshot? capabilities;

  bool get isWebPlatform => _isWebOverride ?? kIsWeb;

  bool get isStorePurchaseSyncEnabled =>
      _storePurchaseSyncEnabledOverride ??
      (_modules?.isEnabled(FeatureModuleIds.storePurchaseSync) ?? true);

  bool get canToggleStorageMode =>
      !isWebPlatform && isBffConfigured && isStorePurchaseSyncEnabled;

  bool _canCallBffForMode(CredentialStorageMode mode) {
    if (!isBffConfigured || !isStorePurchaseSyncEnabled) return false;
    return isWebPlatform || mode == CredentialStorageMode.serverBff;
  }

  void _onModulesChanged() {
    if (!isStorePurchaseSyncEnabled) {
      if (storageMode == CredentialStorageMode.serverBff) {
        storageMode = CredentialStorageMode.deviceOnly;
      }
      if (isWebPlatform) {
        connections = [];
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _modules?.removeListener(_onModulesChanged);
    super.dispose();
  }

  String? get bffHost {
    final host = _bffClient?.baseUri?.host.trim();
    return (host == null || host.isEmpty) ? null : host;
  }

  CredentialStorageMode storageMode = CredentialStorageMode.deviceOnly;
  ProxyConsentRecord? consentRecord;
  String? storageSwitchError;
  bool switchingStorageMode = false;

  bool get needsProxyConsent {
    if (!isBffConfigured) return false;
    final host = bffHost;
    if (host == null) return false;
    final prefs = _storagePreferences;
    if (prefs != null) {
      return !prefs.hasValidConsent(consentRecord, bffHost: host);
    }
    return !CredentialStoragePreferences.validateConsent(
      consentRecord,
      bffHost: host,
    );
  }

  List<Connection> connections = [];

  /// The id of the source being connected or disconnected.
  String? activeSource;
  bool connectionFailed = false;

  WebViewController get webview => _oauthService.webViewController;

  /// Refreshes sanitized store/capability availability from the integration BFF.
  Future<void> loadCapabilities() async {
    final client = _bffClient;
    if (client == null ||
        !client.isConfigured ||
        !isStorePurchaseSyncEnabled ||
        (!isWebPlatform && storageMode != CredentialStorageMode.serverBff)) {
      return;
    }
    try {
      final snapshot = await client.fetchCapabilities();
      capabilities = snapshot;
      _capabilitiesCache?.update(snapshot);
      notifyListeners();
    } catch (error, stack) {
      _logger.w(
        'Failed to load integration capabilities',
        error: error,
        stackTrace: stack,
      );
    }
  }

  /// Evaluates the effective client UX decision for ([sourceId], [capability]).
  EffectiveCapabilityDecision capabilityDecision(
    String sourceId,
    IntegrationCapabilityKey capability, {
    bool isRemoteConfigModuleEnabled = true,
    bool isAlreadyConnected = false,
    bool hasCachedStaticBarcode = false,
  }) => _availabilityEvaluator.evaluate(
    sourceId: sourceId,
    capability: capability,
    snapshot: _capabilitiesCache?.current ?? capabilities,
    isRemoteConfigModuleEnabled: isRemoteConfigModuleEnabled,
    isAlreadyConnected: isAlreadyConnected,
    hasCachedStaticBarcode: hasCachedStaticBarcode,
  );

  /// Evaluates the effective store-level UX decision for [connection]
  /// (covering store-wide manual overrides and `receipts` availability).
  EffectiveCapabilityDecision storeDecision(
    Connection connection, {
    bool isRemoteConfigModuleEnabled = true,
  }) => capabilityDecision(
    connection.sourceId,
    IntegrationCapabilityKey.receipts,
    isRemoteConfigModuleEnabled: isRemoteConfigModuleEnabled,
    isAlreadyConnected: connection.isConnected,
  );

  /// Reads every source's connection for one account session. Read again
  /// when the account or its session changes during the read, a switch
  /// away and back included, so the list never mixes two sessions.
  Future<void> loadConnections() => _loadConnections(resetFailure: true);

  Future<void> _loadConnections({required bool resetFailure}) async {
    if (resetFailure) {
      connectionFailed = false;
    }
    while (true) {
      final account = _oauthService.signedInAccount;
      final session = _oauthService.signedInSession;

      var loadedMode =
          isWebPlatform && isBffConfigured && isStorePurchaseSyncEnabled
          ? CredentialStorageMode.serverBff
          : CredentialStorageMode.deviceOnly;
      ProxyConsentRecord? loadedConsent;
      if (account != null && _storagePreferences != null) {
        if (!isWebPlatform && isStorePurchaseSyncEnabled) {
          loadedMode = await _storagePreferences.getStorageMode(account);
        }
        loadedConsent = await _storagePreferences.getConsentRecord(account);
      }

      final useBff = _canCallBffForMode(loadedMode);
      Map<String, BffConnectionStatus>? bffStatuses;
      var bffUnavailable = false;
      var loadedCapabilities = _capabilitiesCache?.current ?? capabilities;
      if (useBff) {
        try {
          final remote = await _bffClient!.listConnections();
          bffStatuses = {for (final status in remote) status.sourceId: status};
        } on SourceException catch (error, stack) {
          if (error.kind == SourceErrorKind.notConnected && account == null) {
            bffStatuses = const {};
          } else {
            bffUnavailable = true;
            _logger.w(
              'Failed to load BFF integration connections',
              error: error,
              stackTrace: stack,
            );
          }
        } catch (error, stack) {
          bffUnavailable = true;
          _logger.w(
            'Failed to load BFF integration connections',
            error: error,
            stackTrace: stack,
          );
        }
        try {
          final snapshot = await _bffClient!.fetchCapabilities();
          loadedCapabilities = snapshot;
          _capabilitiesCache?.update(snapshot);
        } catch (error, stack) {
          _logger.w(
            'Failed to load integration capabilities',
            error: error,
            stackTrace: stack,
          );
        }
      }

      final loaded = <Connection>[];
      for (final adapter in sources.adapters) {
        if (isWebPlatform) {
          if (!useBff) {
            continue;
          }
          loaded.add(
            _mergeConnection(
              sourceId: adapter.id,
              local: null,
              bff: bffStatuses?[adapter.id],
              bffUnavailable: bffUnavailable,
              mode: loadedMode,
            ),
          );
          continue;
        }

        final local = await adapter.connection();
        if (!useBff) {
          if (local != null) loaded.add(_connectionWithoutBff(local));
          continue;
        }

        final bff = bffStatuses?[adapter.id];
        if (local == null && bff == null && !bffUnavailable) {
          continue;
        }
        loaded.add(
          _mergeConnection(
            sourceId: adapter.id,
            local: local,
            bff: bff,
            bffUnavailable: bffUnavailable,
            mode: loadedMode,
          ),
        );
      }

      if (_oauthService.signedInAccount == account &&
          _oauthService.signedInSession == session) {
        storageMode = loadedMode;
        consentRecord = loadedConsent;
        capabilities = loadedCapabilities;
        connections = loaded;
        break;
      }
    }
    notifyListeners();
  }

  Connection _connectionWithoutBff(Connection local) {
    if (_isWebOverride == null || local.isWebOverride == _isWebOverride) {
      return local;
    }
    return Connection(
      sourceId: local.sourceId,
      accessToken: local.accessToken,
      refreshToken: local.refreshToken,
      idToken: local.idToken,
      accessTokenExpiration: local.accessTokenExpiration,
      issue: local.issue,
      custody: local.custody,
      isWebOverride: _isWebOverride,
      connected: local.isConnected,
    );
  }

  Connection _mergeConnection({
    required String sourceId,
    required Connection? local,
    required BffConnectionStatus? bff,
    required bool bffUnavailable,
    required CredentialStorageMode mode,
  }) {
    if (isWebPlatform) {
      if (bffUnavailable) {
        return Connection(
          sourceId: sourceId,
          issue: ConnectionIssue.temporarilyUnavailable,
          custody: CredentialCustody.serverBff,
          isWebOverride: _isWebOverride,
          hasBffStatus: true,
          connected: false,
        );
      }
      return switch (bff?.state) {
        BffConnectionState.connected => Connection(
          sourceId: sourceId,
          custody: CredentialCustody.serverBff,
          isWebOverride: _isWebOverride,
          lastSyncedAt: bff?.updatedAt,
          bffStatusMessage: bff?.memberLabel,
          hasBffStatus: true,
          connected: true,
        ),
        BffConnectionState.needsReconnect => Connection(
          sourceId: sourceId,
          issue: ConnectionIssue.reconnectRequired,
          custody: CredentialCustody.serverBff,
          isWebOverride: _isWebOverride,
          lastSyncedAt: bff?.updatedAt,
          bffStatusMessage: bff?.memberLabel,
          hasBffStatus: true,
          connected: false,
        ),
        BffConnectionState.unavailable => Connection(
          sourceId: sourceId,
          issue: ConnectionIssue.temporarilyUnavailable,
          custody: CredentialCustody.serverBff,
          isWebOverride: _isWebOverride,
          lastSyncedAt: bff?.updatedAt,
          bffStatusMessage: bff?.memberLabel,
          hasBffStatus: true,
          connected: false,
        ),
        BffConnectionState.disconnected || null => Connection(
          sourceId: sourceId,
          custody: CredentialCustody.none,
          isWebOverride: _isWebOverride,
          lastSyncedAt: bff?.updatedAt,
          bffStatusMessage: bff?.memberLabel,
          hasBffStatus: true,
          connected: false,
        ),
      };
    }

    final localHealthy =
        local != null && local.isConnected && local.issue == null;

    if (bff != null) {
      switch (bff.state) {
        case BffConnectionState.connected:
          return Connection(
            sourceId: sourceId,
            accessToken: local?.accessToken,
            refreshToken: local?.refreshToken,
            idToken: local?.idToken,
            accessTokenExpiration: local?.accessTokenExpiration,
            custody: CredentialCustody.serverBff,
            isWebOverride: _isWebOverride,
            lastSyncedAt: bff.updatedAt,
            bffStatusMessage: bff.memberLabel,
            hasBffStatus: true,
            connected: true,
          );
        case BffConnectionState.needsReconnect:
          if (localHealthy) {
            return Connection(
              sourceId: sourceId,
              accessToken: local.accessToken,
              refreshToken: local.refreshToken,
              idToken: local.idToken,
              accessTokenExpiration: local.accessTokenExpiration,
              custody: CredentialCustody.localDevice,
              isWebOverride: _isWebOverride,
              hasBffStatus: true,
              connected: true,
            );
          }
          return Connection(
            sourceId: sourceId,
            issue: ConnectionIssue.reconnectRequired,
            custody: CredentialCustody.serverBff,
            isWebOverride: _isWebOverride,
            lastSyncedAt: bff.updatedAt,
            bffStatusMessage: bff.memberLabel,
            hasBffStatus: true,
            connected: false,
          );
        case BffConnectionState.unavailable:
          if (localHealthy) {
            return Connection(
              sourceId: sourceId,
              accessToken: local.accessToken,
              refreshToken: local.refreshToken,
              idToken: local.idToken,
              accessTokenExpiration: local.accessTokenExpiration,
              custody: CredentialCustody.localDevice,
              isWebOverride: _isWebOverride,
              hasBffStatus: true,
              connected: true,
            );
          }
          return Connection(
            sourceId: sourceId,
            issue: ConnectionIssue.temporarilyUnavailable,
            custody: CredentialCustody.serverBff,
            isWebOverride: _isWebOverride,
            lastSyncedAt: bff.updatedAt,
            bffStatusMessage: bff.memberLabel,
            hasBffStatus: true,
            connected: false,
          );
        case BffConnectionState.disconnected:
          break;
      }
    }

    if (local != null && (local.isConnected || local.issue != null)) {
      return Connection(
        sourceId: sourceId,
        accessToken: local.accessToken,
        refreshToken: local.refreshToken,
        idToken: local.idToken,
        accessTokenExpiration: local.accessTokenExpiration,
        issue: local.issue,
        custody: local.isConnected
            ? CredentialCustody.localDevice
            : CredentialCustody.none,
        isWebOverride: _isWebOverride,
        hasBffStatus: true,
        connected: local.isConnected,
      );
    }

    if (bffUnavailable && mode == CredentialStorageMode.serverBff) {
      return Connection(
        sourceId: sourceId,
        issue: ConnectionIssue.temporarilyUnavailable,
        custody: CredentialCustody.serverBff,
        isWebOverride: _isWebOverride,
        hasBffStatus: true,
        connected: false,
      );
    }

    return Connection(
      sourceId: sourceId,
      custody: CredentialCustody.none,
      isWebOverride: _isWebOverride,
      lastSyncedAt: bff?.updatedAt,
      bffStatusMessage: bff?.memberLabel,
      hasBffStatus: true,
      connected: false,
    );
  }

  /// Records acceptance of the current proxy transparency notice for the
  /// signed-in account and configured BFF host.
  Future<void> acceptProxyConsent() async {
    final account = _oauthService.signedInAccount;
    final host = bffHost;
    if (account == null || host == null) return;
    await _storagePreferences?.recordConsent(account, bffHost: host);
    consentRecord =
        await _storagePreferences?.getConsentRecord(account) ??
        ProxyConsentRecord(
          version: currentProxyConsentVersion,
          acceptedAt: DateTime.now().toUtc(),
          bffHost: host.toLowerCase(),
        );
    notifyListeners();
  }

  /// Switches credential storage mode on mobile between [CredentialStorageMode.deviceOnly]
  /// and [CredentialStorageMode.serverBff].
  ///
  /// Switching `deviceOnly` -> `serverBff` requires valid proxy consent (either
  /// already recorded for [currentProxyConsentVersion] and [bffHost], or
  /// [consentAccepted] == `true`), hands off existing local tokens to the BFF,
  /// and wipes local device tokens without revoking grants at the store.
  ///
  /// Switching `serverBff` -> `deviceOnly` immediately purges server-side
  /// tokens via [IIntegrationBffClient.disconnect].
  Future<bool> switchStorageMode(
    CredentialStorageMode target, {
    bool consentAccepted = false,
  }) async {
    final account = _oauthService.signedInAccount;
    final session = _oauthService.signedInSession;
    if (activeSource != null ||
        switchingStorageMode ||
        account == null ||
        !canToggleStorageMode) {
      return false;
    }

    switchingStorageMode = true;
    storageSwitchError = null;
    notifyListeners();

    try {
      if (target == CredentialStorageMode.serverBff) {
        final host = bffHost;
        if (host == null) return false;
        var currentConsent =
            await _storagePreferences?.getConsentRecord(account) ??
            consentRecord;
        final valid =
            _storagePreferences?.hasValidConsent(
              currentConsent,
              bffHost: host,
            ) ??
            CredentialStoragePreferences.validateConsent(
              currentConsent,
              bffHost: host,
            );
        if (!valid) {
          if (!consentAccepted) {
            return false;
          }
          await _storagePreferences?.recordConsent(account, bffHost: host);
          currentConsent =
              await _storagePreferences?.getConsentRecord(account) ??
              ProxyConsentRecord(
                version: currentProxyConsentVersion,
                acceptedAt: DateTime.now().toUtc(),
                bffHost: host.toLowerCase(),
              );
          consentRecord = currentConsent;
        }

        if (_oauthService.signedInAccount != account ||
            _oauthService.signedInSession != session) {
          return false;
        }

        for (final adapter in sources.adapters) {
          final local = await adapter.connection();
          if (_oauthService.signedInAccount != account ||
              _oauthService.signedInSession != session) {
            return false;
          }
          if (local != null &&
              local.accessToken != null &&
              local.refreshToken != null) {
            await _bffClient!.handoffTokens(
              sourceId: adapter.id,
              accessToken: local.accessToken!,
              refreshToken: local.refreshToken!,
              idToken: local.idToken,
              expiresAt: local.accessTokenExpiration,
              consentVersion: currentConsent!.version,
            );
            await _clearLocalGrant(adapter.id, account: account);
          }
        }

        if (_oauthService.signedInAccount != account ||
            _oauthService.signedInSession != session) {
          return false;
        }
        await _storagePreferences?.setStorageMode(
          account,
          CredentialStorageMode.serverBff,
        );
        storageMode = CredentialStorageMode.serverBff;
        await loadConnections();
        return true;
      }

      // Switching serverBff -> deviceOnly: purge server-side tokens first.
      final targets = <String>{
        for (final c in connections)
          if (c.custody == CredentialCustody.serverBff) c.sourceId,
      };
      final remote = await _bffClient!.listConnections();
      for (final status in remote) {
        if (status.state != BffConnectionState.disconnected) {
          targets.add(status.sourceId);
        }
      }

      for (final sourceId in targets) {
        if (_oauthService.signedInAccount != account ||
            _oauthService.signedInSession != session) {
          return false;
        }
        try {
          await _bffClient.disconnect(sourceId);
        } on SourceException catch (error) {
          if (error.kind != SourceErrorKind.notConnected) rethrow;
        }
        if (_oauthService.signedInAccount == account) {
          await _onSourceDisconnected?.call(sourceId);
        }
        await _syncAfterSourceDisconnect(sourceId, account: account);
      }

      if (_oauthService.signedInAccount != account ||
          _oauthService.signedInSession != session) {
        return false;
      }
      await _storagePreferences?.setStorageMode(
        account,
        CredentialStorageMode.deviceOnly,
      );
      storageMode = CredentialStorageMode.deviceOnly;
      await loadConnections();
      return true;
    } catch (error, stack) {
      storageSwitchError = error.toString();
      _logger.e(
        'Failed to switch credential storage mode',
        error: error,
        stackTrace: stack,
      );
      await loadConnections();
      return false;
    } finally {
      switchingStorageMode = false;
      notifyListeners();
    }
  }

  void cancelConnection() {
    final id = activeSource;
    if (id != null) sources.byId(id)?.cancelConnect();
  }

  /// The account a disconnect confirmation must capture before it opens.
  String? get signedInAccount => _oauthService.signedInAccount;

  /// Revokes and clears the grant of the source [id], then reloads the list.
  ///
  /// [account] is who confirmed. Passing it keeps a switch during the
  /// dialog from disconnecting the account that is signed in afterwards.
  Future<void> disconnect(String id, {String? account}) async {
    if (activeSource != null) return;

    final sessionAccount = account ?? _oauthService.signedInAccount;
    final existing = connections.where((c) => c.sourceId == id).firstOrNull;
    activeSource = id;
    notifyListeners();
    try {
      if (!isWebPlatform) {
        await _adapter(id).disconnect(account: sessionAccount);
      }
      final shouldDisconnectBff =
          isBffConfigured &&
          isStorePurchaseSyncEnabled &&
          (isWebPlatform ||
              existing?.custody == CredentialCustody.serverBff ||
              storageMode == CredentialStorageMode.serverBff);
      if (shouldDisconnectBff &&
          (sessionAccount == null ||
              _oauthService.signedInAccount == sessionAccount)) {
        try {
          await _bffClient!.disconnect(id);
        } on SourceException catch (error) {
          if (error.kind != SourceErrorKind.notConnected) rethrow;
        }
      }
      if (sessionAccount == _oauthService.signedInAccount) {
        await _onSourceDisconnected?.call(id);
      }
      await _syncAfterSourceDisconnect(id, account: sessionAccount);
    } catch (error, stack) {
      _logger.e(
        'Failed to disconnect grocery provider',
        error: error,
        stackTrace: stack,
      );
    } finally {
      activeSource = null;
      await loadConnections();
    }
  }

  Future<void> _syncAfterSourceDisconnect(
    String sourceId, {
    String? account,
  }) async {
    if (account == null ||
        account.trim().isEmpty ||
        _loyaltyCardStore == null) {
      return;
    }
    await _loyaltyCardStore.clearSourceCache(account, sourceId);
    if (account != _oauthService.signedInAccount) {
      return;
    }
    await _homeWidgetSync?.onSourceDisconnected(
      account,
      sourceId,
      _loyaltyCardStore,
    );
  }

  /// Connects the source [id]; an unknown id fails the connection.
  Future<void> connect(String id) async {
    if (activeSource != null || isWebPlatform) return;

    final existing = connections.where((c) => c.sourceId == id).firstOrNull;
    final decision = existing != null
        ? storeDecision(existing)
        : capabilityDecision(id, IntegrationCapabilityKey.receipts);
    if (!decision.canStartNewConnection) {
      _logger.w(
        'Refusing to start connection for $id: '
        '${decision.availability.name} (${decision.reason.name})',
      );
      return;
    }

    if (storageMode == CredentialStorageMode.serverBff &&
        (!isBffConfigured ||
            !isStorePurchaseSyncEnabled ||
            needsProxyConsent)) {
      connectionFailed = true;
      _logger.w('Cannot connect in serverBff mode without valid proxy consent');
      notifyListeners();
      return;
    }

    final account = _oauthService.signedInAccount;
    final session = _oauthService.signedInSession;
    activeSource = id;
    connectionFailed = false;
    notifyListeners();

    try {
      await _adapter(id).connect();

      if (storageMode == CredentialStorageMode.serverBff) {
        if (_oauthService.signedInAccount != account ||
            _oauthService.signedInSession != session) {
          throw StateError('Account session changed during handoff');
        }
        final local = await _adapter(id).connection();
        if (local == null ||
            local.accessToken == null ||
            local.refreshToken == null) {
          throw StateError('No local tokens available for BFF handoff');
        }
        final consentVersion =
            consentRecord?.version ?? currentProxyConsentVersion;
        try {
          await _bffClient!.handoffTokens(
            sourceId: id,
            accessToken: local.accessToken!,
            refreshToken: local.refreshToken!,
            idToken: local.idToken,
            expiresAt: local.accessTokenExpiration,
            consentVersion: consentVersion,
          );
        } catch (error) {
          // Do not leave user believing it is synced; remove temporary local
          // grant without revoking at store and surface failure cleanly.
          try {
            await _clearLocalGrant(id, account: account);
          } catch (_) {}
          rethrow;
        }
        await _clearLocalGrant(id, account: account);
      }

      await loadConnections();
    } on OAuthAuthorizationCancelled {
      return;
    } catch (error, stack) {
      connectionFailed = true;
      _logger.e(
        'Failed to connect grocery provider',
        error: error,
        stackTrace: stack,
      );
      if (storageMode == CredentialStorageMode.serverBff) {
        await _loadConnections(resetFailure: false);
      }
    } finally {
      activeSource = null;
      notifyListeners();
    }
  }

  Future<void> _clearLocalGrant(String id, {String? account}) async {
    final adapter = _adapter(id);
    if (adapter is OAuthSourceAdapter) {
      await adapter.clearLocalGrant(account: account);
      return;
    }
    for (final provider in Provider.values) {
      if (provider.name == id) {
        await _oauthService.clearLocalGrant(provider, account: account);
        return;
      }
    }
  }

  SourceAdapter _adapter(String id) =>
      sources.byId(id) ?? (throw StateError('No source adapter for $id'));
}
