/// The persisted [DomainLifecycle] implementation (ADR 0013, Phase 2 S7).
///
/// Every domain's [DomainMode] lives in one prefix-scoped
/// `domain_lifecycle` scope of the local key-value store (D10), so the mode
/// survives a restart and the erasure runner's `clearAll` wipes it with
/// everything else. [LocalDomainLifecycle.load] hydrates the saved modes into
/// memory once at startup, so [DomainLifecycle.modeOf] stays a synchronous
/// map read for every stock command; a domain no mode was ever set for is
/// [DomainMode.active].
library;

import 'package:injectable/injectable.dart';

import '../../contracts/domain_lifecycle.dart';
import '../lifecycle/app_tasks.dart';
import '../storage/local_key_value_store.dart';

/// The `domain_lifecycle` store scope every mode is persisted under.
const String domainLifecycleScope = 'domain_lifecycle';

@LazySingleton(as: DomainLifecycle)
class LocalDomainLifecycle implements DomainLifecycle {
  LocalDomainLifecycle(this._store);

  final LocalKeyValueStore _store;

  /// The loaded modes, keyed by domain id; a missing key is active.
  final Map<String, DomainMode> _modes = {};

  /// The change listeners, in registration order.
  final List<
    void Function(String domainId, DomainMode previous, DomainMode next)
  >
  _listeners = [];

  ScopedKeyValueStore get _scope => _store.scope(domainLifecycleScope);

  String get _prefix => '$domainLifecycleScope:';

  @override
  DomainMode modeOf(String domainId) => _modes[domainId] ?? DomainMode.active;

  @override
  bool isActive(String domainId) => modeOf(domainId) == DomainMode.active;

  @override
  bool isPaused(String domainId) => modeOf(domainId) == DomainMode.paused;

  @override
  bool isDisabled(String domainId) => modeOf(domainId) == DomainMode.disabled;

  @override
  Future<void> setMode(String domainId, DomainMode mode) async {
    final previous = modeOf(domainId);
    _modes[domainId] = mode;
    await _scope.setString(domainId, mode.name);
    for (final listener in List.of(_listeners)) {
      listener(domainId, previous, mode);
    }
  }

  @override
  Future<void> load() async {
    final keys = await _store.keysWithPrefix(_prefix);
    for (final key in keys) {
      final domainId = key.substring(_prefix.length);
      if (domainId.isEmpty) continue;
      final mode = DomainMode.tryByName(await _store.getString(key) ?? '');
      // An unrecognized value reads as the default: active.
      if (mode != null) _modes[domainId] = mode;
    }
  }

  /// Notifies [listener] of every later mode change and returns its
  /// unsubscribe callback.
  void Function() addListener(
    void Function(String domainId, DomainMode previous, DomainMode next)
    listener,
  ) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  @override
  void requireActive(String domainId) {
    final mode = modeOf(domainId);
    if (mode != DomainMode.active) {
      throw DomainPausedException(domainId: domainId, mode: mode);
    }
  }
}

/// Loads the persisted domain modes at startup, so every later
/// [DomainLifecycle.modeOf] reads the saved mode synchronously.
@Named('domain_lifecycle_load')
@LazySingleton(as: StartupTask)
class DomainLifecycleLoadTask implements StartupTask {
  DomainLifecycleLoadTask(this._lifecycle);

  final DomainLifecycle _lifecycle;

  @override
  String get id => 'domain_lifecycle_load';

  /// Earlier than most tasks: the modes gate every domain write.
  @override
  int get priority => 10;

  @override
  Future<void> run() => _lifecycle.load();
}
