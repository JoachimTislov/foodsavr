import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../constants/adaptive_layout.dart';
import '../../constants/material3_config.dart';
import '../../routes/page_trail.dart';
import '../../utils/app_theme.dart';

/// A single breadcrumb segment resolved from a GoRouter path.
class BreadcrumbItem {
  final String path;
  final String? translationKey;
  final String fallbackLabel;

  const BreadcrumbItem({
    required this.path,
    this.translationKey,
    required this.fallbackLabel,
  });

  /// Returns the localized label when a translation key is mapped, otherwise
  /// falls back to the human-readable segment label.
  String resolveLabel() {
    final key = translationKey;
    if (key == null) return fallbackLabel;
    return _translate(key);
  }

  static String _translate(String key) => switch (key) {
    'breadcrumbs.inventory' => 'breadcrumbs.inventory'.tr(),
    'breadcrumbs.catalog' => 'breadcrumbs.catalog'.tr(),
    'breadcrumbs.myData' => 'breadcrumbs.myData'.tr(),
    'breadcrumbs.shopping' => 'breadcrumbs.shopping'.tr(),
    'breadcrumbs.modeSwitcher' => 'breadcrumbs.modeSwitcher'.tr(),
    _ => key.tr(),
  };
}

/// Shows breadcrumbs above [child]. Medium and expanded windows use a
/// full-width bar; compact windows show an inline trail when the path is
/// nested, including pages pushed on the branch's [trail]. There the
/// breadcrumbs replace the back button ([AppBreadcrumbs.handlesBack]).
class AppBreadcrumbs extends StatelessWidget {
  final Widget child;
  final String? pathOverride;
  final ValueChanged<String>? onNavigate;

  /// Pages pushed on the current branch, appended after the path segments.
  final PageTrail? trail;

  /// When a custom mode is active, the trail is `Dashboard › <name>`.
  final String? currentModeLabel;

  const AppBreadcrumbs({
    super.key,
    required this.child,
    this.pathOverride,
    this.onNavigate,
    this.trail,
    this.currentModeLabel,
  });

  /// Whether breadcrumbs above [context] take the place of its back button.
  static bool handlesBack(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BreadcrumbScope>()?.active ??
      false;

  /// Maps known GoRouter path segments to existing translation keys in
  /// `assets/translations/en.json` and `nb.json`.
  static const Map<String, String> segmentTranslationKeys = {
    'dashboard': 'dashboard.title',
    'my-inventory': 'breadcrumbs.inventory',
    'shopping-lists': 'breadcrumbs.shopping',
    'my-products': 'product.all_products',
    'expiry': 'dashboard.expiry',
    'products': 'product.all_products',
    'registry': 'breadcrumbs.catalog',
    'receipts': 'receipt.listTitle',
    'waste': 'waste.title',
    'activity': 'activity.title',
    'transfer': 'transfer.title',
    'transfers': 'transfer.title',
    'settings': 'settings.title',
    'catalog-review': 'catalog.review.title',
    'profile': 'profile.title',
    'functionality': 'settings.sections.functionality',
    'import-export': 'settings.sections.importExport',
    'connections': 'settings.sections.social',
    'appearance': 'settings.appearance',
    'language': 'settings.language',
    'theme': 'settings.theme_mode',
    'changelog': 'changelog.title',
    'integrations': 'settings.integrations.title',
    'catalog': 'breadcrumbs.catalog',
    'about': 'settings.about',
    'licenses': 'settings.licenses.title',
    'web-view': 'settings.integrations.title',
    'barcode-scan': 'product.scanBarcode',
    'import': 'importView.title',
    'cards': 'loyaltyCards.title',
    'select-products': 'product.select',
    'privacy': 'settings.privacy_policy',
    'terms': 'settings.terms_of_service',
    'delete-account': 'profile.delete_account',
    'mode-switcher': 'breadcrumbs.modeSwitcher',
    'my-data': 'breadcrumbs.myData',
  };

  /// Sibling shell roots that sit under Dashboard in the mode path.
  static const Set<String> _dashboardChildRoots = {
    'my-inventory',
    'shopping-lists',
    'settings',
    'catalog',
    'registry',
  };

  /// Parses [rawPath] into ordered [BreadcrumbItem] entries with cumulative
  /// navigation paths.
  static List<BreadcrumbItem> resolveBreadcrumbs(String rawPath) {
    final uri = Uri.tryParse(rawPath);
    final segments = (uri?.pathSegments ?? const <String>[])
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isEmpty) return const [];

    final items = <BreadcrumbItem>[];
    final first = segments.first.toLowerCase();
    if (_dashboardChildRoots.contains(first)) {
      items.add(
        const BreadcrumbItem(
          path: '/dashboard',
          translationKey: 'dashboard.title',
          fallbackLabel: 'Dashboard',
        ),
      );
    }

    final buffer = StringBuffer();
    String? parent;
    for (final segment in segments) {
      buffer.write('/$segment');
      final normalized = segment.toLowerCase();
      items.add(
        BreadcrumbItem(
          path: buffer.toString(),
          translationKey: _translationKeyFor(normalized, parent: parent),
          fallbackLabel: parent == 'licenses'
              ? segment
              : _formatFallback(segment),
        ),
      );
      parent = normalized;
    }
    return items;
  }

  static String? _translationKeyFor(String segment, {String? parent}) {
    if (segment == 'catalog' && parent == 'settings') {
      return 'settings.catalogReview.section';
    }
    return segmentTranslationKeys[segment];
  }

  static String _formatFallback(String segment) {
    final words = segment
        .split(RegExp(r'[-_]+'))
        .where((word) => word.isNotEmpty)
        .map(
          (word) =>
              '${word[0].toUpperCase()}${word.length > 1 ? word.substring(1) : ''}',
        )
        .toList();
    return words.isEmpty ? segment : words.join(' ');
  }

  /// Path of the top-most page inside the shell, including imperatively pushed
  /// routes. Root-level routes such as legal modals are ignored.
  static String shellPath(RouteMatchList configuration) {
    final shell = configuration.matches.whereType<ShellRouteMatch>().lastOrNull;
    if (shell == null) return configuration.uri.path;
    RouteMatchBase leaf = shell.matches.last;
    while (leaf is ShellRouteMatch) {
      leaf = leaf.matches.last;
    }
    return leaf is ImperativeRouteMatch
        ? leaf.matches.uri.path
        : leaf.matchedLocation;
  }

  @override
  Widget build(BuildContext context) {
    final delegate = pathOverride == null
        ? GoRouter.maybeOf(context)?.routerDelegate
        : null;
    final trail = this.trail;
    return ListenableBuilder(
      listenable: Listenable.merge([?delegate, ?trail]),
      builder: (context, _) => _buildWithPath(
        context,
        delegate == null
            ? pathOverride ?? ''
            : shellPath(delegate.currentConfiguration),
      ),
    );
  }

  Widget _buildWithPath(BuildContext context, String path) {
    final compact = WindowSize.of(context).isCompact;
    final navigate = onNavigate ?? (target) => context.go(target);
    final pages = trail?.routes ?? const [];
    final modeLabel = currentModeLabel;
    final crumbs = [
      if (modeLabel != null) ...[
        _Crumb(
          label: 'dashboard.title'.tr(),
          onTap: () {
            trail?.popTo(null);
            navigate('/dashboard');
          },
        ),
        _Crumb(label: modeLabel, onTap: () {}),
      ] else
        for (final crumb in resolveBreadcrumbs(path))
          _Crumb(
            label: crumb.resolveLabel(),
            onTap: () {
              trail?.popTo(null);
              navigate(crumb.path);
            },
          ),
      for (final route in pages)
        _Crumb(
          label: route.settings.name ?? '',
          onTap: () => trail?.popTo(route),
        ),
    ];
    final showTrail = crumbs.isNotEmpty && (!compact || crumbs.length > 1);
    final mediaQuery = MediaQuery.of(context);

    // The tree shape never changes, so [child] keeps its state.
    return Column(
      children: [
        if (showTrail)
          _BreadcrumbBar(crumbs: crumbs, compact: compact)
        else
          const SizedBox.shrink(),
        Expanded(
          child: MediaQuery(
            // The bar already consumes the top inset.
            data: showTrail
                ? mediaQuery.removePadding(removeTop: true)
                : mediaQuery,
            child: _BreadcrumbScope(active: showTrail, child: child),
          ),
        ),
      ],
    );
  }
}

class _BreadcrumbScope extends InheritedWidget {
  final bool active;

  const _BreadcrumbScope({required this.active, required super.child});

  @override
  bool updateShouldNotify(_BreadcrumbScope oldWidget) =>
      active != oldWidget.active;
}

class _Crumb {
  final String label;
  final VoidCallback onTap;

  const _Crumb({required this.label, required this.onTap});
}

class _BreadcrumbBar extends StatelessWidget {
  final List<_Crumb> crumbs;
  final bool compact;

  const _BreadcrumbBar({required this.crumbs, required this.compact});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final horizontalPadding = AdaptiveLayout.tokensOf(context).pagePadding.left;

    return Material(
      color: colorScheme.surface,
      child: SafeArea(
        left: false,
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              container: true,
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: AppSizes.control),
                padding: EdgeInsets.symmetric(
                  horizontal: horizontalPadding,
                  vertical: compact ? 0 : Material3Config.spacing6,
                ),
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < crumbs.length; i++) ...[
                        if (i > 0)
                          ExcludeSemantics(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: Material3Config.spacing4,
                              ),
                              child: Icon(
                                Icons.chevron_right,
                                size: 16,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        if (i < crumbs.length - 1)
                          _BreadcrumbLink(
                            label: crumbs[i].label,
                            onTap: crumbs[i].onTap,
                          )
                        else
                          Text(
                            crumbs[i].label,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: colorScheme.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (!compact)
              Divider(
                height: 1,
                thickness: 1,
                color: colorScheme.outlineVariant,
              ),
          ],
        ),
      ),
    );
  }
}

class _BreadcrumbLink extends StatefulWidget {
  final String label;
  final VoidCallback onTap;

  const _BreadcrumbLink({required this.label, required this.onTap});

  @override
  State<_BreadcrumbLink> createState() => _BreadcrumbLinkState();
}

class _BreadcrumbLinkState extends State<_BreadcrumbLink> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final linkColor = AppTheme.linkColorFor(theme.brightness);
    final hoverColor = AppTheme.linkHoverColorFor(theme.brightness);
    final focusColor = AppTheme.focusRingColorFor(theme.brightness);
    final activeColor = _isHovered ? hoverColor : linkColor;

    // A button node of its own: Flutter web renders a link without a URL as
    // plain text, and giving it one would reload the page on click. The name
    // says where it goes, so it does not repeat the rail button's label
    // (Settings is a button there; a crumb also named Settings is a duplicate).
    return Semantics(
      container: true,
      button: true,
      label: 'a11y.backToSection'.tr(namedArgs: {'section': widget.label}),
      excludeSemantics: true,
      onTap: widget.onTap,
      child: InkWell(
        onTap: widget.onTap,
        mouseCursor: SystemMouseCursors.click,
        hoverColor: Colors.transparent,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        focusColor: Colors.transparent,
        onHover: (hovered) {
          if (_isHovered != hovered) {
            setState(() => _isHovered = hovered);
          }
        },
        onFocusChange: (focused) {
          if (_isFocused != focused) {
            setState(() => _isFocused = focused);
          }
        },
        borderRadius: BorderRadius.circular(Material3Config.radiusDesktopSmall),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: Material3Config.spacing4,
            vertical: Material3Config.spacing4,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(
              Material3Config.radiusDesktopSmall,
            ),
            border: _isFocused
                ? Border.all(
                    color: focusColor,
                    width: Material3Config.focusRingWidth,
                  )
                : null,
          ),
          child: Text(
            widget.label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: activeColor,
              fontWeight: FontWeight.w600,
              decoration: (_isHovered || _isFocused)
                  ? TextDecoration.underline
                  : TextDecoration.none,
              decorationColor: activeColor,
            ),
          ),
        ),
      ),
    );
  }
}
