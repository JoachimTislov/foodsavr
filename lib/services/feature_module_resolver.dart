import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../controllers/preferences_controller.dart';
import 'beta_access_service.dart';
import 'feature_module_registry.dart';
import 'feature_module_remote_config.dart';

/// Resolves the bundled catalog against its live inputs (ADR 0008): the
/// Remote Config kill switches, the beta groups the user belongs to (admins
/// included), and the modules the user hid in their account preferences.
/// [modules] is replaced, and listeners notified, whenever any input
/// changes, so a module switched off remotely disappears from a running app
/// together with its dependents.
@lazySingleton
class FeatureModuleResolver extends ChangeNotifier {
  final FeatureModuleRegistry _catalog;
  final FeatureModuleRemoteConfig _remote;
  final PreferencesController _preferences;

  /// Optional so existing graphs and tests without a beta service keep
  /// working; when absent, no beta group grants anything.
  final BetaAccessService? _beta;
  late FeatureModuleRegistry _modules;

  FeatureModuleResolver(
    this._catalog,
    this._remote,
    this._preferences, {
    BetaAccessService? betaAccess,
  }) : _beta = betaAccess {
    _modules = _resolve();
    _remote.addListener(_update);
    _preferences.addListener(_onPreferences);
    _beta?.addListener(_update);
    unawaited(_beta?.reload());
  }

  /// The current resolution; entry points ask it through `FeatureModuleScope`.
  FeatureModuleRegistry get modules => _modules;

  bool isEnabled(String moduleId) => _modules.isEnabled(moduleId);

  /// Hides or shows a module the user may hide; the choice syncs with the
  /// account preferences. A failed sync is rethrown, as by
  /// [PreferencesController].
  Future<void> setHidden(String moduleId, bool hidden) {
    if (!_catalog.module(moduleId).userHideable) {
      throw ArgumentError.value(moduleId, 'moduleId', 'not user-hideable');
    }
    return _preferences.setModuleHidden(moduleId, hidden);
  }

  FeatureModuleRegistry _resolve() => _catalog.resolve(
    remoteEnabled: _remote.isOn,
    betaIncludes: (module) =>
        module.betaGroup != null &&
        (_beta?.hasAccess(module.betaGroup!) ?? false),
    hidden: _preferences.hiddenModules,
  );

  /// Other preferences change too; only hidden modules matter here.
  void _onPreferences() {
    if (!setEquals(_preferences.hiddenModules, _modules.hidden)) _update();
  }

  void _update() {
    _modules = _resolve();
    notifyListeners();
  }

  @override
  void dispose() {
    _remote.removeListener(_update);
    _preferences.removeListener(_onPreferences);
    _beta?.removeListener(_update);
    super.dispose();
  }
}
