import 'package:flutter/material.dart';

import '../../constants/adaptive_layout.dart';
import '../../constants/material3_config.dart';
import 'adaptive_sheet.dart';

/// Presents one full view as a modal route: a full-screen page on Compact
/// windows and a fixed-width centered dialog on Medium and Expanded windows,
/// matching [AdaptiveSheet]'s dialog presentation.
///
/// The dialog keeps the width of [AdaptiveSheet.dialogWidth] and at most 85%
/// of the window height, so full views (scanners, batch sessions) no longer
/// stretch across wide screens. Pop with a value to return it.
class AdaptiveRoute {
  const AdaptiveRoute._();

  /// Pushes [builder]'s view on the root navigator, adaptive to the window
  /// size. Returns the value the route is popped with.
  static Future<T?> push<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    bool barrierDismissible = true,
  }) {
    if (WindowSize.of(context).isCompact) {
      return Navigator.of(
        context,
        rootNavigator: true,
      ).push<T>(MaterialPageRoute<T>(fullscreenDialog: true, builder: builder));
    }
    return showDialog<T>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: barrierDismissible,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      builder: (context) => AdaptiveRouteDialog(child: builder(context)),
    );
  }
}

/// A GoRouter [Page] with the same adaptive presentation as
/// [AdaptiveRoute.push]: a full-screen page on Compact windows, a
/// fixed-width dialog on Medium and Expanded ones. A cold load by URL (no
/// underlying route) stays full-screen.
class AdaptivePage<T> extends Page<T> {
  const AdaptivePage({
    required this.child,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
  });

  final Widget child;

  @override
  Route<T> createRoute(BuildContext context) {
    if (WindowSize.of(context).isCompact) {
      return MaterialPageRoute<T>(builder: (_) => child, settings: this);
    }
    return DialogRoute<T>(
      context: context,
      settings: this,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      builder: (routeContext) {
        final isStandalone = ModalRoute.of(routeContext)?.isFirst ?? false;
        if (isStandalone) return child;
        return AdaptiveRouteDialog(child: child);
      },
    );
  }
}

/// The fixed-size dialog frame that carries a full view on Medium and
/// Expanded windows.
class AdaptiveRouteDialog extends StatelessWidget {
  const AdaptiveRouteDialog({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(
          Radius.circular(Material3Config.radiusExtraLarge),
        ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: AdaptiveSheet.dialogWidth,
          maxWidth: AdaptiveSheet.dialogWidth,
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: child,
      ),
    );
  }
}
