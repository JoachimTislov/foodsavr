import 'package:flutter/material.dart';

import '../../services/feature_module_resolver.dart';
import '../../platform/feature_modules/feature_module_scope.dart';

/// Hands the live resolution of [resolver] to the entry points below it as a
/// [FeatureModuleScope]. A module switched off in Remote Config or hidden by
/// the user rebuilds them, so its entry points disappear at once.
class FeatureModuleResolverScope extends StatelessWidget {
  final FeatureModuleResolver resolver;
  final Widget child;

  const FeatureModuleResolverScope({
    super.key,
    required this.resolver,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: resolver,
    builder: (context, child) =>
        FeatureModuleScope(modules: resolver.modules, child: child!),
    child: child,
  );
}
