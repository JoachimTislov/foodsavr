import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../controllers/preferences_controller.dart';
import '../models/mode_switcher_preferences.dart';
import 'feature_module_registry.dart';

/// Persists [ModeSwitcherPreferences] and exposes the live mode list for the
/// navigation rail and [ModeFab]. `showModeButton` delegates to
/// [PreferencesController.showModeButton] so there is a single source of truth.
@lazySingleton
class ModeSwitcherService extends ChangeNotifier {
  final PreferencesController _preferences;

  ModeSwitcherService(this._preferences) {
    _preferences.addListener(notifyListeners);
  }

  ModeSwitcherPreferences get preferences =>
      _preferences.preferences.modeSwitcher.normalized();

  bool get showModeButton => _preferences.showModeButton;

  ModeFabEdge get fabEdge => preferences.fabEdge;

  ModeStart get start => preferences.start;

  /// Feature module that gates [modeId], or null for Dashboard.
  static String? moduleFor(String modeId) => switch (modeId) {
    ShellModeIds.shopping => FeatureModuleIds.shoppingLists,
    ShellModeIds.expiry => FeatureModuleIds.expiryTracking,
    ShellModeIds.inventory => FeatureModuleIds.inventoryData,
    ShellModeIds.activity => FeatureModuleIds.activity,
    ShellModeIds.catalog => FeatureModuleIds.sharedCatalog,
    _ => null,
  };

  /// Current shell branch for a mode that already has a destination.
  static int? branchFor(String modeId) => switch (modeId) {
    ShellModeIds.dashboard => 0,
    ShellModeIds.inventory => 1,
    ShellModeIds.shopping => 2,
    _ => null,
  };

  /// Whether [modeId]'s module is available. Dashboard is always available.
  bool moduleAvailable(
    String modeId, {
    bool Function(String moduleId)? offersUi,
  }) {
    final module = moduleFor(modeId);
    if (module == null) return true;
    return offersUi?.call(module) ?? true;
  }

  /// Active modes whose modules are available, Dashboard rules applied.
  List<String> visibleModes({bool Function(String moduleId)? offersUi}) {
    final available = [
      for (final id in preferences.activeModes)
        if (moduleAvailable(id, offersUi: offersUi)) id,
    ];
    if (available.length >= 2 && available.contains(ShellModeIds.dashboard)) {
      return [
        ShellModeIds.dashboard,
        ...available.where((id) => id != ShellModeIds.dashboard),
      ];
    }
    if (available.length >= 2 &&
        !available.contains(ShellModeIds.dashboard) &&
        preferences.isEnabled(ShellModeIds.dashboard)) {
      return [ShellModeIds.dashboard, ...available];
    }
    return available;
  }

  /// Modes that map onto the current bottom bar and rail.
  List<String> navigationModes({bool Function(String moduleId)? offersUi}) => [
    for (final id in visibleModes(offersUi: offersUi))
      if (branchFor(id) != null) id,
  ];

  Future<void> setEnabled(String id, bool shown) =>
      _save((current) => current.setEnabled(id, shown));

  Future<void> reorder(int oldIndex, int newIndex) =>
      _save((current) => current.reorder(oldIndex, newIndex));

  Future<void> move(String id, int delta) =>
      _save((current) => current.move(id, delta));

  Future<void> setFabEdge(ModeFabEdge edge) =>
      _save((current) => current.copyWith(fabEdge: edge));

  Future<void> setStart(ModeStart start) =>
      _save((current) => current.copyWith(start: start));

  Future<void> setShowModeButton(bool shown) =>
      _preferences.setShowModeButton(shown);

  Future<void> rememberMode(String id) {
    if (preferences.lastUsedMode == id) return Future.value();
    return _save((current) => current.copyWith(lastUsedMode: id));
  }

  Future<void> _save(
    ModeSwitcherPreferences Function(ModeSwitcherPreferences current) change,
  ) => _preferences.update(
    (current) => current.copyWith(modeSwitcher: change(current.modeSwitcher)),
  );

  @override
  void dispose() {
    _preferences.removeListener(notifyListeners);
    super.dispose();
  }
}
