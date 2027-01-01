import 'package:flutter/foundation.dart';

/// Predefined shell modes (v1). The [id] is the stable handle that later
/// custom modes and agent-generated views share.
enum ShellModeId {
  dashboard,
  shopping,
  expiry,
  inventory,
  products,
  activity,
  catalog,
}

/// One named combination of module and widget state inside the adaptive shell.
class ShellMode {
  final ShellModeId id;

  /// Primary modes sit on the rail and at the top of the ModeFab menu.
  /// Secondary modes sit under More / More views.
  final bool primary;

  const ShellMode({required this.id, required this.primary});
}

/// Built-in v1 modes, in switcher order.
const shellModes = <ShellMode>[
  ShellMode(id: ShellModeId.dashboard, primary: true),
  ShellMode(id: ShellModeId.shopping, primary: true),
  ShellMode(id: ShellModeId.expiry, primary: true),
  ShellMode(id: ShellModeId.inventory, primary: true),
  ShellMode(id: ShellModeId.products, primary: true),
  ShellMode(id: ShellModeId.activity, primary: false),
  ShellMode(id: ShellModeId.catalog, primary: false),
];

/// Holds the active shell [mode]. Route changes and the ModeFab / rail write
/// through [select]; listeners rebuild the chrome.
class AppModeController extends ChangeNotifier {
  ShellModeId _mode = ShellModeId.dashboard;

  ShellModeId get mode => _mode;

  void select(ShellModeId mode) {
    if (_mode == mode) return;
    _mode = mode;
    notifyListeners();
  }
}
