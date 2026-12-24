import 'package:flutter/widgets.dart';

import '../../services/app_mode_service.dart';
import '../../services/feature_module_registry.dart';

/// Hands the [FeatureModuleRegistry] and optional [AppModeService] to entry
/// points below it. Without a scope every module counts as enabled and every
/// UI surface counts as shown.
class FeatureModuleScope extends InheritedWidget {
  final FeatureModuleRegistry modules;
  final AppModeService? appModes;

  const FeatureModuleScope({
    super.key,
    required this.modules,
    this.appModes,
    required super.child,
  });

  static bool isEnabled(BuildContext context, String moduleId) =>
      context
          .dependOnInheritedWidgetOfExactType<FeatureModuleScope>()
          ?.modules
          .isEnabled(moduleId) ??
      true;

  /// Whether [moduleId]'s UI should be offered in navigation, dashboard
  /// sections, and other presentation entry points. This is independent of
  /// [isEnabled], which remains the API and kill-switch gate (#952).
  static bool showsUi(BuildContext context, String moduleId) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<FeatureModuleScope>();
    final modes = scope?.appModes;
    if (modes == null) return true;
    final surface = _uiSurfaceFor(moduleId);
    return modes.showsUi(surface);
  }

  /// Whether [moduleId] is both API-enabled and offered as a UI surface.
  static bool offersUi(BuildContext context, String moduleId) =>
      isEnabled(context, moduleId) && showsUi(context, moduleId);

  static String _uiSurfaceFor(String moduleId) =>
      moduleId == FeatureModuleIds.inventoryData
      ? FeatureModuleIds.inventory
      : moduleId;

  @override
  bool updateShouldNotify(FeatureModuleScope oldWidget) =>
      modules != oldWidget.modules || appModes != oldWidget.appModes;
}

/// Pops [context]'s route after the current frame when its module turns off.
void scheduleModuleOffPop(
  BuildContext context, {
  Object? result,
  VoidCallback? beforePop,
}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    beforePop?.call();
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    if (route == null) {
      navigator.pop(result);
      return;
    }
    if (!route.isActive) return;
    navigator.popUntil((candidate) => candidate == route);
    if (route.isCurrent) navigator.pop(result);
  });
}
