import 'package:json_annotation/json_annotation.dart';

/// Predefined shell modes for the #1033 mode switcher (Dashboard, Shopping,
/// Expiry, Inventory, Products, Activity, Catalog). Distinct from the #952
/// app-mode catalog, which only hides module UI surfaces.
abstract final class ShellModeIds {
  static const dashboard = 'dashboard';
  static const shopping = 'shopping';
  static const expiry = 'expiry';
  static const inventory = 'inventory';
  static const products = 'products';
  static const activity = 'activity';
  static const catalog = 'catalog';

  static const predefined = [
    dashboard,
    shopping,
    expiry,
    inventory,
    products,
    activity,
    catalog,
  ];

  static const defaultEnabled = {
    dashboard,
    shopping,
    expiry,
    inventory,
    products,
  };
}

/// Which edge the floating mode button docks to.
enum ModeFabEdge { left, right }

/// Which mode the app opens on.
enum ModeStart { dashboard, lastUsed }

/// Account-synced configuration of the mode switcher (#1126).
class ModeSwitcherPreferences {
  static const defaults = ModeSwitcherPreferences();

  /// Mode ids in switcher order. Unknown ids from a newer client are kept.
  final List<String> order;

  /// Enabled mode ids. At least one remains. Unknown ids are kept.
  final Set<String> enabled;

  final ModeFabEdge fabEdge;
  final ModeStart start;

  /// Last mode the user opened, used when [start] is [ModeStart.lastUsed].
  final String? lastUsedMode;

  const ModeSwitcherPreferences({
    this.order = ShellModeIds.predefined,
    this.enabled = ShellModeIds.defaultEnabled,
    this.fabEdge = ModeFabEdge.right,
    this.start = ModeStart.dashboard,
    this.lastUsedMode,
  });

  factory ModeSwitcherPreferences.fromJson(Map<String, dynamic>? json) {
    if (json == null) return defaults;
    return ModeSwitcherPreferences(
      order: _stringList(json['order']) ?? ShellModeIds.predefined,
      enabled: _stringSet(json['enabled']) ?? ShellModeIds.defaultEnabled,
      fabEdge: _enumByName(
        ModeFabEdge.values,
        json['fabEdge'],
        ModeFabEdge.right,
      ),
      start: _enumByName(ModeStart.values, json['start'], ModeStart.dashboard),
      lastUsedMode: json['lastUsedMode'] as String?,
    ).normalized();
  }

  Map<String, dynamic> toJson() => {
    'order': order,
    'enabled': enabled.toList()..sort(),
    'fabEdge': fabEdge.name,
    'start': start.name,
    if (lastUsedMode != null) 'lastUsedMode': lastUsedMode,
  };

  /// Enabled predefined modes in [order], with Dashboard pinned first when
  /// two or more modes are active.
  List<String> get activeModes {
    final enabledKnown = [
      for (final id in _completeOrder)
        if (enabled.contains(id) && ShellModeIds.predefined.contains(id)) id,
    ];
    if (enabledKnown.length >= 2 &&
        enabledKnown.contains(ShellModeIds.dashboard)) {
      return [
        ShellModeIds.dashboard,
        ...enabledKnown.where((id) => id != ShellModeIds.dashboard),
      ];
    }
    return enabledKnown;
  }

  bool get pinsDashboard => activeModes.length >= 2;

  bool isEnabled(String id) => enabled.contains(id);

  bool canDisable(String id) =>
      enabled.contains(id) &&
      enabled.intersection(ShellModeIds.predefined.toSet()).length > 1;

  ModeSwitcherPreferences copyWith({
    List<String>? order,
    Set<String>? enabled,
    ModeFabEdge? fabEdge,
    ModeStart? start,
    String? lastUsedMode,
    bool clearLastUsedMode = false,
  }) => ModeSwitcherPreferences(
    order: order ?? this.order,
    enabled: enabled ?? this.enabled,
    fabEdge: fabEdge ?? this.fabEdge,
    start: start ?? this.start,
    lastUsedMode: clearLastUsedMode
        ? null
        : (lastUsedMode ?? this.lastUsedMode),
  );

  /// Applies Dashboard pin, minimum-one, and a complete predefined order.
  ModeSwitcherPreferences normalized() {
    final complete = _completeOrder;
    var nextEnabled = {...enabled.where((id) => id.isNotEmpty)};
    final knownEnabled = nextEnabled.intersection(
      ShellModeIds.predefined.toSet(),
    );
    final functional = knownEnabled.difference({ShellModeIds.dashboard});
    if (functional.length >= 2) {
      nextEnabled.add(ShellModeIds.dashboard);
    } else if (functional.length == 1) {
      nextEnabled.remove(ShellModeIds.dashboard);
    } else {
      nextEnabled.add(ShellModeIds.dashboard);
    }
    return copyWith(order: complete, enabled: nextEnabled);
  }

  ModeSwitcherPreferences setEnabled(String id, bool shown) {
    if (!ShellModeIds.predefined.contains(id)) return this;
    if (!shown && !canDisable(id)) return this;
    if (id == ShellModeIds.dashboard && pinsDashboard) return this;
    final next = {...enabled};
    shown ? next.add(id) : next.remove(id);
    if (shown &&
        next.intersection(ShellModeIds.predefined.toSet()).length >= 2) {
      next.add(ShellModeIds.dashboard);
    }
    return copyWith(enabled: next).normalized();
  }

  ModeSwitcherPreferences reorder(int oldIndex, int newIndex) {
    final movable = [
      for (final id in _completeOrder)
        if (ShellModeIds.predefined.contains(id) &&
            (id != ShellModeIds.dashboard || !pinsDashboard))
          id,
    ];
    if (oldIndex < 0 ||
        oldIndex >= movable.length ||
        newIndex < 0 ||
        newIndex >= movable.length) {
      return this;
    }
    final moved = [...movable];
    final item = moved.removeAt(oldIndex);
    moved.insert(newIndex, item);
    final rest = [
      for (final id in _completeOrder)
        if (!moved.contains(id) && id != ShellModeIds.dashboard) id,
    ];
    return copyWith(
      order: [
        if (_completeOrder.contains(ShellModeIds.dashboard))
          ShellModeIds.dashboard,
        ...moved.where((id) => id != ShellModeIds.dashboard),
        ...rest,
      ],
    ).normalized();
  }

  ModeSwitcherPreferences move(String id, int delta) {
    final movable = [
      for (final mode in _completeOrder)
        if (ShellModeIds.predefined.contains(mode) &&
            (mode != ShellModeIds.dashboard || !pinsDashboard))
          mode,
    ];
    final index = movable.indexOf(id);
    if (index < 0) return this;
    return reorder(index, index + delta);
  }

  List<String> get _completeOrder {
    final seen = <String>{};
    return [
      for (final id in order)
        if (seen.add(id)) id,
      for (final id in ShellModeIds.predefined)
        if (seen.add(id)) id,
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is ModeSwitcherPreferences &&
      _listEquals(order, other.order) &&
      _setEquals(enabled, other.enabled) &&
      fabEdge == other.fabEdge &&
      start == other.start &&
      lastUsedMode == other.lastUsedMode;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(order),
    Object.hashAllUnordered(enabled),
    fabEdge,
    start,
    lastUsedMode,
  );
}

/// Reads a nested [ModeSwitcherPreferences] map, defaulting when absent.
class ModeSwitcherPreferencesConverter
    implements JsonConverter<ModeSwitcherPreferences, Object?> {
  const ModeSwitcherPreferencesConverter();

  @override
  ModeSwitcherPreferences fromJson(Object? json) {
    if (json is Map<String, dynamic>) {
      return ModeSwitcherPreferences.fromJson(json);
    }
    if (json is Map) {
      return ModeSwitcherPreferences.fromJson(Map<String, dynamic>.from(json));
    }
    return ModeSwitcherPreferences.defaults;
  }

  @override
  Object? toJson(ModeSwitcherPreferences object) => object.toJson();
}

List<String>? _stringList(Object? value) {
  if (value is! List) return null;
  return [
    for (final item in value)
      if (item is String) item,
  ];
}

Set<String>? _stringSet(Object? value) {
  if (value is List) {
    return {
      for (final item in value)
        if (item is String) item,
    };
  }
  return null;
}

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) {
  if (name is! String) return fallback;
  for (final value in values) {
    if (value.name == name) return value;
  }
  return fallback;
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _setEquals(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);
