import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../constants/material3_config.dart';
import '../../utils/app_theme.dart';

/// A GoRouter [Page] that presents its [child] inside a translucent
/// [DialogRoute].
///
/// When pushed on top of an existing route, the underlying screen remains
/// visible behind the scrim and dismissing pops back to it. When opened via a
/// direct URL cold load (no underlying route), the modal renders over a plain
/// themed surface and dismissing navigates to [fallbackRoute]. The app router
/// puts a page under document modals (see `bindModalUnderlay`).
class ModalDialogPage<T> extends Page<T> {
  const ModalDialogPage({
    required this.child,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
    this.barrierDismissible = true,
    this.barrierLabel,
    this.barrierColor,
    this.fallbackRoute = '/',
  });

  final Widget child;
  final bool barrierDismissible;
  final String? barrierLabel;
  final Color? barrierColor;
  final String fallbackRoute;

  @override
  Route<T> createRoute(BuildContext context) {
    final scrimColor = barrierColor ?? Colors.black.withValues(alpha: 0.4);
    return DialogRoute<T>(
      context: context,
      settings: this,
      useSafeArea: false,
      barrierDismissible: barrierDismissible,
      barrierLabel:
          barrierLabel ??
          MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: scrimColor,
      builder: (routeContext) {
        final isStandalone = ModalRoute.of(routeContext)?.isFirst ?? false;
        if (!isStandalone) {
          return SafeArea(child: child);
        }
        return _StandaloneModalHost(
          scrimColor: scrimColor,
          barrierDismissible: barrierDismissible,
          onDismiss: () => UrlModalDialog.dismiss(
            routeContext,
            fallbackRoute: fallbackRoute,
          ),
          child: child,
        );
      },
    );
  }
}

/// Footer cross-link shown inside a [UrlModalDialog].
class UrlModalLink {
  const UrlModalLink({required this.label, required this.location});

  final String label;
  final String location;
}

/// Small centered modal frame backed by a URL route. The header's close icon
/// is its only close control.
///
/// Sized to match lightweight form modals ([AppSizes.dialogWidth] max width, 16px corners)
/// rather than a full-width stretched page.
class UrlModalDialog extends StatelessWidget {
  const UrlModalDialog({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.iconColor,
    this.footerLinks = const [],
    this.fallbackRoute = '/',
    this.onClose,
  });

  static const double maxWidth = AppSizes.dialogWidth;
  static const double maxHeight = AppSizes.dialogMaxHeight;
  static const double borderRadius = Material3Config.radiusLarge;

  final String title;
  final IconData icon;
  final Color? iconColor;
  final Widget child;
  final List<UrlModalLink> footerLinks;
  final String fallbackRoute;
  final VoidCallback? onClose;

  /// Pops the current modal when opened from within the app, or falls back to
  /// [fallbackRoute] when opened directly by URL.
  static void dismiss(BuildContext context, {String fallbackRoute = '/'}) {
    final navigator = Navigator.of(context);
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      if (navigator.canPop()) {
        // Pop from the navigator that owns this dialog. During a route
        // transition, GoRouter's new shell branch might not be mounted yet.
        navigator.pop();
      } else {
        router.go(fallbackRoute);
      }
      return;
    }
    navigator.maybePop();
  }

  /// Switches between URL-backed modals without stacking duplicates over the
  /// underlying screen.
  static void navigateToModal(BuildContext context, String location) {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pushReplacement(location);
    } else {
      router.go(location);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final effectiveMaxHeight = math.min(maxHeight, viewportHeight * 0.85);
    final handleClose =
        onClose ?? () => dismiss(context, fallbackRoute: fallbackRoute);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Semantics(
        identifier: 'url-modal-card',
        container: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: maxWidth,
            maxHeight: effectiveMaxHeight,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _UrlModalHeader(
                icon: icon,
                iconColor: iconColor,
                title: title,
                onClose: handleClose,
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  child: child,
                ),
              ),
              if (footerLinks.isNotEmpty) ...[
                const Divider(height: 1),
                _UrlModalFooter(links: footerLinks),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _UrlModalHeader extends StatelessWidget {
  const _UrlModalHeader({
    required this.icon,
    required this.title,
    required this.onClose,
    this.iconColor,
  });

  final IconData icon;
  final Color? iconColor;
  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
      child: Row(
        children: [
          Icon(icon, size: 22, color: iconColor ?? colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            key: const Key('url_modal_close_icon'),
            icon: const Icon(Icons.close),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _UrlModalFooter extends StatelessWidget {
  const _UrlModalFooter({required this.links});

  final List<UrlModalLink> links;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final link in links)
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () =>
                        UrlModalDialog.navigateToModal(context, link.location),
                    child: Text(link.label),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StandaloneModalHost extends StatelessWidget {
  const _StandaloneModalHost({
    required this.scrimColor,
    required this.barrierDismissible,
    required this.onDismiss,
    required this.child,
  });

  final Color scrimColor;
  final bool barrierDismissible;
  final VoidCallback onDismiss;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: barrierDismissible
          ? {const SingleActivator(LogicalKeyboardKey.escape): onDismiss}
          : const {},
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: colorScheme.surface,
          body: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  key: const Key('url_modal_standalone_scrim'),
                  behavior: HitTestBehavior.opaque,
                  onTap: barrierDismissible ? onDismiss : null,
                  child: ColoredBox(color: scrimColor),
                ),
              ),
              SafeArea(child: child),
            ],
          ),
        ),
      ),
    );
  }
}
