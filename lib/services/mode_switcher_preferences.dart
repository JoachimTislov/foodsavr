import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../constants/stock_status.dart';
import '../controllers/list_query.dart';
import '../controllers/list_query_state.dart';
import '../controllers/preferences_controller.dart';
import '../models/custom_mode.dart';
import '../models/mode_switcher_preferences.dart';
import 'feature_module_registry.dart';

/// Persists [ModeSwitcherPreferences], custom modes (#1127), and the active
/// global mode for the navigation rail and [ModeFab]. `showModeButton`
/// delegates to [PreferencesController.showModeButton] so there is a single
/// source of truth.
@lazySingleton
class ModeSwitcherService extends ChangeNotifier {
  final PreferencesController _preferences;
  int _ids = 0;

  ModeSwitcherService(this._preferences) {
    _preferences.addListener(notifyListeners);
  }

  ModeSwitcherPreferences get preferences =>
      _preferences.preferences.modeSwitcher.normalized();

  bool get showModeButton => _preferences.showModeButton;

  ModeFabEdge get fabEdge => preferences.fabEdge;

  ModeStart get start => preferences.start;

  List<CustomMode> get customModes =>
      List.unmodifiable(_preferences.preferences.customModes);

  String get currentModeId => _preferences.preferences.currentModeId;

  CustomMode? get currentCustomMode {
    final id = currentModeId;
    for (final mode in customModes) {
      if (mode.id == id) return mode;
    }
    return null;
  }

  bool get canAddCustomMode => customModes.length < CustomMode.maxCustomModes;

  /// Active custom mode name for breadcrumbs, or null on a predefined mode.
  String? get currentCustomModeName => currentCustomMode?.name;

  /// Feature module that gates [modeId], or null for Dashboard.
  static String? moduleFor(String modeId) => switch (modeId) {
    ShellModeIds.shopping => FeatureModuleIds.shoppingLists,
    ShellModeIds.expiry => FeatureModuleIds.expiryTracking,
    ShellModeIds.inventory => FeatureModuleIds.inventoryData,
    ShellModeIds.products => FeatureModuleIds.inventoryData,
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

  Future<CustomMode> addCustomMode({
    required String name,
    required CustomModeBaseView baseView,
    String? collectionId,
    String? status,
    String sort = 'original',
    String icon = 'star_outline',
  }) async {
    if (!canAddCustomMode) {
      throw StateError(
        'Custom modes are capped at ${CustomMode.maxCustomModes}.',
      );
    }
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Custom mode name is required.');
    }
    final mode = CustomMode(
      id: 'custom-${DateTime.now().microsecondsSinceEpoch}-${_ids++}',
      name: trimmed,
      baseView: baseView,
      collectionId: collectionId,
      status: status,
      sort: sort,
      icon: CustomMode.icons.contains(icon) ? icon : 'star_outline',
    );
    await _preferences.update(
      (current) => current.copyWith(
        customModes: [...current.customModes, mode],
        currentModeId: mode.id,
      ),
    );
    return mode;
  }

  Future<void> updateCustomMode(CustomMode mode) async {
    await _preferences.update((current) {
      return current.copyWith(
        customModes: [
          for (final existing in current.customModes)
            if (existing.id == mode.id) mode else existing,
        ],
      );
    });
  }

  /// Removes [id] and returns the deleted mode plus its former index, or
  /// null when it was already gone. Activates dashboard when the deleted
  /// mode was current.
  Future<(CustomMode, int)?> deleteCustomMode(String id) async {
    final modes = [...customModes];
    final index = modes.indexWhere((mode) => mode.id == id);
    if (index < 0) return null;
    final removed = modes.removeAt(index);
    final nextCurrent = currentModeId == id
        ? ShellModeIds.dashboard
        : currentModeId;
    await _preferences.update(
      (current) =>
          current.copyWith(customModes: modes, currentModeId: nextCurrent),
    );
    return (removed, index);
  }

  Future<void> restoreCustomMode(CustomMode mode, int index) async {
    if (customModes.any((existing) => existing.id == mode.id)) return;
    if (!canAddCustomMode) return;
    final next = [...customModes];
    final at = index.clamp(0, next.length);
    next.insert(at, mode);
    await _preferences.update(
      (current) => current.copyWith(customModes: next, currentModeId: mode.id),
    );
  }

  Future<void> activate(String modeId) {
    return _preferences.update(
      (current) => current.copyWith(currentModeId: modeId),
    );
  }

  /// Applies the active custom mode's filters onto [query] when it belongs
  /// to [baseView] (expiry modes project onto inventory lists).
  void applyProjection(ListQueryState query, CustomModeBaseView baseView) {
    final mode = currentCustomMode;
    if (mode == null) return;
    final matches =
        mode.baseView == baseView ||
        (baseView == CustomModeBaseView.inventory &&
            mode.baseView == CustomModeBaseView.expiry);
    if (!matches) return;
    query.update(() {
      query.collectionId = mode.collectionId;
      query.status = ProductStatus.values.asNameMap()[mode.status];
      query.sort = ListSort.values.asNameMap()[mode.sort] ?? query.sort;
    });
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
