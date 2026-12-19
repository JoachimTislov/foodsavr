import 'dart:async';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:logger/logger.dart';

/// The remote step of module resolution (ADR 0008): one Remote Config boolean
/// per kill-switchable module (`module_<id>`), used as a kill switch and for
/// percentage rollouts. Remote Config never gates plans.
///
/// Starts from the bundled defaults, so resolution works offline and before
/// the first fetch; [start] fetches once, follows real-time updates where the
/// platform supports them, and [refresh] fetches again when the app resumes.
/// Without a [FirebaseRemoteConfig] (emulator runs) the bundled defaults stay.
class FeatureModuleRemoteConfig extends ChangeNotifier {
  final FirebaseRemoteConfig? _remoteConfig;
  final Map<String, bool> _defaults;
  final Logger _logger;

  /// Whether the bundled defaults encode the production catalog
  /// (deployEnvironment == 'production'): an unregistered key fails closed.
  final bool production;
  final List<Duration> _retryDelays;
  late Map<String, bool> _values = Map.of(_defaults);
  StreamSubscription<RemoteConfigUpdate>? _updates;
  AppLifecycleListener? _lifecycle;
  Future<bool>? _cachedLoad;
  bool _defaultsLoaded = false;
  bool _started = false;
  bool _disposed = false;

  /// How often a launch may fetch again. Real-time updates do not wait for it.
  /// Five minutes is Firebase's documented development floor: a kill switch
  /// still reaches a client whose real-time connection dropped, without
  /// fetching on every resume.
  static const minimumFetchInterval = Duration(minutes: 5);
  static const fetchTimeout = Duration(seconds: 10);

  /// Waits before each retry of a failed first fetch (#730). Bounded: after
  /// the last one, cached values or the bundled defaults stay until real-time
  /// updates or the next launch. [start] is not awaited at startup, so the
  /// retries never hold the app or its loader.
  static const defaultRetryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 6),
  ];

  FeatureModuleRemoteConfig(
    this._remoteConfig,
    this._defaults,
    this._logger, {
    this.production = false,
    List<Duration> retryDelays = defaultRetryDelays,
  }) : _retryDelays = retryDelays;

  /// Whether the parameter [key] leaves its module on. A key without a
  /// registered bundled default reads as off in production and on elsewhere
  /// (#942): a kill-switchable module that is off in production must not
  /// light up when its default registration or Remote Config is missing.
  bool isOn(String key) {
    final value = _values[key];
    if (value != null) return value;
    return !production;
  }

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
    await _setFetchInterval(remoteConfig, minimumFetchInterval);
    await _fetchWithRetry(remoteConfig);
    if (_disposed) return;
    _refresh();
    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(refresh()));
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

  /// Fetches again after the app returns to the foreground, so a kill switch
  /// published while the app was backgrounded applies without a restart.
  /// Resume ignores [minimumFetchInterval]: a toggle in the last few minutes
  /// still has to reach a client whose real-time connection dropped.
  Future<void> refresh() async {
    final remoteConfig = _remoteConfig;
    if (remoteConfig == null || !_started || _disposed) return;
    await _setFetchInterval(remoteConfig, Duration.zero);
    await _fetchWithRetry(remoteConfig);
    if (_disposed) return;
    await _setFetchInterval(remoteConfig, minimumFetchInterval);
    if (_disposed) return;
    _refresh();
  }

  Future<void> _setFetchInterval(
    FirebaseRemoteConfig remoteConfig,
    Duration interval,
  ) async {
    try {
      await remoteConfig.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: fetchTimeout,
          minimumFetchInterval: interval,
        ),
      );
    } catch (e) {
      _logger.w('Could not apply Remote Config settings: $e');
    }
  }

  /// Fetches and activates, retrying a failure after each of [_retryDelays].
  /// Meanwhile the values already in effect stay.
  Future<void> _fetchWithRetry(FirebaseRemoteConfig remoteConfig) async {
    for (var attempt = 0; ; attempt++) {
      try {
        await remoteConfig.fetchAndActivate();
        return;
      } catch (e) {
        if (attempt >= _retryDelays.length) {
          // Activated values from an earlier launch, else the bundled defaults.
          _logger.w('Remote Config fetch failed; using cached values: $e');
          return;
        }
        _logger.i('Remote Config fetch failed; retrying: $e');
      }
      await Future<void>.delayed(_retryDelays[attempt]);
      if (_disposed) return;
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
    _lifecycle?.dispose();
    super.dispose();
  }
}
