import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../controllers/preferences_controller.dart';
import 'app_mode_catalog.dart';

/// Applies the bundled app modes (#952) as UI visibility only. A mode selects
/// which module UI surfaces are visible; it never calls
/// `PreferencesController.setModuleHidden`, so module resolver and API
/// availability stay exactly as ADR 0008 resolved them. Mode and surface
/// selection live in their own preference fields, synced in one update.
@lazySingleton
class AppModeService extends ChangeNotifier {
  final AppModeCatalog _catalog;
  final PreferencesController _preferences;

  AppModeService(this._catalog, this._preferences) {
    _preferences.addListener(notifyListeners);
  }

  /// The bundled modes the picker offers, `all` first.
  List<AppMode> get modes {
    final ordered = _catalog.modes.toList()
      ..sort((a, b) {
        if (a.id == appModeAll) return -1;
        if (b.id == appModeAll) return 1;
        return a.id.compareTo(b.id);
      });
    return ordered;
  }

  /// The stored mode id; [appModeCustom] when [shownModuleUis] matches no
  /// bundled mode.
  String get currentModeId {
    final stored = _preferences.preferences.appMode;
    if (stored == appModeCustom) return stored;
    return _catalog.has(stored) ? stored : appModeAll;
  }

  /// The stored UI-surface selection; null means every surface (the `all`
  /// mode).
  Set<String>? get shownModuleUis => _preferences.preferences.shownModuleUis;

  bool get isCustom => currentModeId == appModeCustom;

  /// Whether [moduleId]'s UI is shown under the current mode. Availability is
  /// separate: a surface hidden here stays usable through its module's API.
  /// Modules that are not catalog UI surfaces stay shown in every mode.
  bool showsUi(String moduleId) {
    if (!_catalog.uiSurfaces.contains(moduleId)) return true;
    final shown = shownModuleUis;
    if (shown == null) return true;
    return shown.contains(moduleId);
  }

  /// Applies a bundled [modeId] in one synced update: presentation only, so
  /// `hiddenModules`, entitlements and Remote Config are untouched. `all`
  /// clears the explicit surface selection.
  Future<void> applyMode(String modeId) {
    final mode = _catalog.mode(modeId);
    return _preferences.update(
      (current) => current.copyWith(
        appMode: mode.id,
        shownModuleUis: mode.id == appModeAll ? null : {...mode.uiSurfaces},
      ),
    );
  }

  /// Shows or hides one module's UI. When the resulting selection matches a
  /// bundled mode, that mode becomes current; otherwise the selection is kept
  /// as [appModeCustom] so no bundled mode is falsely reported. One synced
  /// update.
  Future<void> setUiSurfaceShown(String moduleId, bool shown) {
    return _preferences.update((current) {
      // `all` stores a null selection, meaning every catalog surface is shown.
      // Materialize that set before a toggle so hiding one surface does not
      // collapse the selection to only the toggled id.
      final next = {
        ...(current.shownModuleUis ?? _catalog.mode(appModeAll).uiSurfaces),
      };
      shown ? next.add(moduleId) : next.remove(moduleId);
      final bundled = _catalog.matching(next);
      return current.copyWith(
        appMode: bundled?.id ?? appModeCustom,
        shownModuleUis: bundled?.id == appModeAll ? null : next,
      );
    });
  }

  @override
  void dispose() {
    _preferences.removeListener(notifyListeners);
    super.dispose();
  }
}
