import 'package:flutter/material.dart';

import '../../platform/feature_modules/feature_module_scope.dart';
import '../../services/app_mode_service.dart';
import '../../services/feature_module_resolver.dart';

/// Hands the live resolution of [resolver] to the entry points below it as a
/// [FeatureModuleScope]. A module switched off in Remote Config or hidden by
/// the user rebuilds them, so its entry points disappear at once. [appModes]
/// keeps UI visibility on nested scopes; when omitted, the parent scope's
/// service is reused.
class FeatureModuleResolverScope extends StatelessWidget {
  final FeatureModuleResolver resolver;
  final AppModeService? appModes;
  final Widget child;

  const FeatureModuleResolverScope({
    super.key,
    required this.resolver,
    this.appModes,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final modes =
        appModes ??
        context
            .dependOnInheritedWidgetOfExactType<FeatureModuleScope>()
            ?.appModes;
    return ListenableBuilder(
      listenable: Listenable.merge([resolver, ?modes]),
      builder: (context, child) => FeatureModuleScope(
        modules: resolver.modules,
        appModes: modes,
        child: child!,
      ),
      child: child,
    );
  }
}
