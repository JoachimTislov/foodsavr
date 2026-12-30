/// Local [DomainLifecycle] implementation backed by a [LocalKeyValueStore].
library;

import 'package:contracts/domain_lifecycle.dart';

import '../../storage.dart';

const _prefix = 'domain_lifecycle:';

/// Pure-Dart [DomainLifecycle] that caches domain modes in memory and persists
/// changes into an optional [LocalKeyValueStore].
final class LocalDomainLifecycle implements DomainLifecycle {
  LocalDomainLifecycle({
    LocalKeyValueStore? store,
    Future<void> Function()? onChanged,
  }) : _store = store,
       _onChanged = onChanged;

  final LocalKeyValueStore? _store;
  final Future<void> Function()? _onChanged;
  final Map<String, DomainMode> _modes = {};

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
    if (mode == DomainMode.active) {
      _modes.remove(domainId);
      await _store?.remove('$_prefix$domainId');
    } else {
      _modes[domainId] = mode;
      await _store?.setString('$_prefix$domainId', mode.name);
    }
    await _onChanged?.call();
  }

  @override
  Future<void> load() async {
    final store = _store;
    if (store == null) return;
    final keys = await store.keysWithPrefix(_prefix);
    _modes.clear();
    for (final key in keys) {
      final raw = await store.getString(key);
      if (raw == null) continue;
      final mode = DomainMode.tryByName(raw);
      if (mode != null && mode != DomainMode.active) {
        _modes[key.substring(_prefix.length)] = mode;
      }
    }
  }

  @override
  void requireActive(String domainId) {
    final mode = modeOf(domainId);
    if (mode != DomainMode.active) {
      throw DomainPausedException(domainId: domainId, mode: mode);
    }
  }
}
