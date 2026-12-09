import 'package:flutter/widgets.dart';

import '../../services/feature_module_registry.dart';

/// Hands the [FeatureModuleRegistry] to the entry points below it. Without a
/// scope every module counts as enabled.
class FeatureModuleScope extends InheritedWidget {
  final FeatureModuleRegistry modules;

  const FeatureModuleScope({
    super.key,
    required this.modules,
    required super.child,
  });

  static bool isEnabled(BuildContext context, String moduleId) =>
      context
          .dependOnInheritedWidgetOfExactType<FeatureModuleScope>()
          ?.modules
          .isEnabled(moduleId) ??
      true;

  @override
  bool updateShouldNotify(FeatureModuleScope oldWidget) =>
      modules != oldWidget.modules;
}
