import 'package:flutter/material.dart';
import 'package:foodsavr/contracts/contracts.dart';

/// Opens the route a typed [RouteIntent] names (ADR 0013, A2).
///
/// A screen hands an intent to this mapping instead of pushing another
/// screen's route itself: the composition shell owns every route, so no
/// screen knows another screen's route and a domain owns no navigation code.
///
/// [ShellIntentRoutes] (lib/app/shell_intent_routes.dart) is the shell's
/// implementation. Screens depend on this interface only: it imports no
/// screen, so the shell can map an intent to a screen without any screen
/// importing one back.
abstract interface class IntentRoutes {
  /// Opens [intent]. The returned future completes with the pushed route's
  /// result once it closed, or immediately when the shell only switched
  /// branches. [onChanged] reports changes made on the opened page.
  Future<T?> open<T>(
    BuildContext context,
    RouteIntent intent, {
    VoidCallback? onChanged,
  });
}
