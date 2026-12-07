import 'dart:async';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';

/// The remote step of module resolution (ADR 0008): one Remote Config boolean
/// per kill-switchable module (`module_<id>`), used as a kill switch and for
/// percentage rollouts. Remote Config never gates plans.
///
/// Starts from the bundled defaults, so resolution works offline and before
/// the first fetch; [start] fetches once and then follows real-time updates
/// where the platform supports them. Without a [FirebaseRemoteConfig]
/// (emulator runs) the bundled defaults stay.
class FeatureModuleRemoteConfig extends ChangeNotifier {
  final FirebaseRemoteConfig? _remoteConfig;
  final Map<String, bool> _defaults;
  final Logger _logger;
  late Map<String, bool> _values = Map.of(_defaults);
  StreamSubscription<RemoteConfigUpdate>? _updates;
  Future<bool>? _cachedLoad;
  bool _defaultsLoaded = false;
  bool _started = false;
  bool _disposed = false;

  /// How often a launch may fetch again. Real-time updates do not wait for it.
  static const minimumFetchInterval = Duration(hours: 1);
  static const fetchTimeout = Duration(seconds: 10);

  FeatureModuleRemoteConfig(this._remoteConfig, this._defaults, this._logger);

  /// Whether the parameter [key] leaves its module on. Unknown keys stay on.
  bool isOn(String key) => _values[key] ?? true;

  /// Registers bundled defaults and applies any values activated on an earlier
  /// launch without waiting on the network.
  Future<void> loadCached() async {
    await _ensureDefaultsLoaded();
  }

  Future<bool> _ensureDefaultsLoaded() {
    if (_defaultsLoaded) return Future.value(true);
    return _cachedLoad ??= _loadDefaults();
  }

  Future<bool> _loadDefaults() async {
    final remoteConfig = _remoteConfig;
    if (remoteConfig == null || _disposed) return false;
    try {
      await remoteConfig.setDefaults(_defaults);
      await remoteConfig.ensureInitialized();
    } catch (e) {
      // Without defaults an unfetched parameter reads as false; stay bundled.
      _logger.w('Remote Config unavailable; using bundled defaults: $e');
      return false;
    }
    if (_disposed) return false;
    _defaultsLoaded = true;
    _refresh();
    return true;
  }

  Future<void> start() async {
    final remoteConfig = _remoteConfig;
    if (remoteConfig == null || _started || _disposed) return;
    _started = true;
    if (!await _ensureDefaultsLoaded() || _disposed) return;
    try {
      await remoteConfig.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: fetchTimeout,
          minimumFetchInterval: minimumFetchInterval,
        ),
      );
      await remoteConfig.fetchAndActivate();
    } catch (e) {
      // Activated values from an earlier launch, else the bundled defaults.
      _logger.w('Remote Config fetch failed; using cached values: $e');
    }
    if (_disposed) return;
    _refresh();
    try {
      _updates = remoteConfig.onConfigUpdated.listen(
        (update) async {
          if (_disposed || !update.updatedKeys.any(_defaults.containsKey)) {
            return;
          }
          try {
            await remoteConfig.activate();
            if (!_disposed) _refresh();
          } catch (e) {
            _logger.w('Could not activate a Remote Config update: $e');
          }
        },
        onError: (Object e) =>
            _logger.w('Remote Config real-time updates stopped: $e'),
      );
    } catch (e) {
      // Platforms without real-time listeners pick up changes on the next fetch.
      _logger.w('Remote Config real-time updates unavailable: $e');
    }
  }

  void _refresh() {
    final remoteConfig = _remoteConfig;
    if (remoteConfig == null || _disposed) return;
    final Map<String, bool> next;
    try {
      next = {for (final key in _defaults.keys) key: remoteConfig.getBool(key)};
    } catch (e) {
      _logger.w('Could not read Remote Config values: $e');
      return;
    }
    if (mapEquals(next, _values)) return;
    _values = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _updates?.cancel();
    super.dispose();
  }
}
