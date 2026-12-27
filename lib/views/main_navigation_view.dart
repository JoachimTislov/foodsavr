import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';

import '../constants/adaptive_layout.dart';
import '../constants/material3_config.dart';
import '../controllers/preferences_controller.dart';
import '../models/action_edge.dart';
import '../models/mode_switcher_preferences.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../routes/page_trail.dart';
import '../service_locator.dart';
import '../services/feature_module_registry.dart';
import '../services/mode_switcher_preferences.dart';
import '../ui/app_mode.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/app_navigation_rail.dart';
import '../widgets/common/mode_fab.dart';

/// App shell: [ModeFab] on compact and medium windows, and a navigation rail
/// from expanded (`>= 840`) with settings at its bottom and [taskBar] above
/// that button, and breadcrumbs above the content.
class MainNavigationView extends StatefulWidget {
  final StatefulNavigationShell navigationShell;

  /// Shown above every branch, such as the pending-sync banner.
  final Widget? statusBanner;

  /// Language, theme and sign-out on the wide-window rail. Compact windows
  /// keep those controls inside Settings.
  final Widget? taskBar;

  const MainNavigationView({
    super.key,
    required this.navigationShell,
    this.statusBanner,
    this.taskBar,
  });

  @override
  State<MainNavigationView> createState() => _MainNavigationViewState();
}

class _MainNavigationViewState extends State<MainNavigationView> {
  // Keeps the branch navigators alive when the window crosses a breakpoint.
  final _bodyKey = GlobalKey();
  final _modes = AppModeController();
  bool _peek = false;
  bool _fabOpen = false;

  PreferencesController? get _preferences =>
      getIt.isRegistered<PreferencesController>()
      ? getIt<PreferencesController>()
      : null;

  @override
  void initState() {
    super.initState();
    _preferences?.addListener(_onPreferences);
    _modes.addListener(_onPreferences);
  }

  @override
  void dispose() {
    _preferences?.removeListener(_onPreferences);
    _modes.removeListener(_onPreferences);
    _modes.dispose();
    super.dispose();
  }

  void _onPreferences() {
    if (mounted) setState(() {});
  }

  /// Maps a destination to its branch and opens that branch at its root, so
  /// no hidden sub-view is restored (#602).
  void _goBranch(int index) {
    PageTrail.branches[index].popTo(null);
    widget.navigationShell.goBranch(index, initialLocation: true);
  }

  void _selectMode(_ShellDestination destination) {
    final mode = destination.mode;
    _modes.select(mode ?? ShellModeId.dashboard);
    if (mode != null && getIt.isRegistered<ModeSwitcherService>()) {
      getIt<ModeSwitcherService>().rememberMode(mode.name);
    }
    setState(() {
      _fabOpen = false;
      _peek = false;
    });
    final path = destination.path;
    if (path != null) {
      PageTrail.branches[destination.branch].popTo(null);
      context.go(path);
      return;
    }
    _goBranch(destination.branch);
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is UserScrollNotification) {
      if (notification.direction == ScrollDirection.reverse && !_peek) {
        setState(() => _peek = true);
      } else if (notification.direction == ScrollDirection.forward && _peek) {
        setState(() => _peek = false);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // `tr()` alone does not rebuild the labels on a language change.
    EasyLocalization.of(context);
    final switcher = getIt.isRegistered<ModeSwitcherService>()
        ? getIt<ModeSwitcherService>()
        : null;
    if (switcher != null) {
      return ListenableBuilder(
        listenable: switcher,
        builder: (context, _) => _buildShell(context, switcher),
      );
    }
    return _buildShell(context, null);
  }

  Widget _buildShell(BuildContext context, ModeSwitcherService? switcher) {
    final width = MediaQuery.sizeOf(context).width;
    final size = WindowSize.fromWidth(width);
    final selectedIndex = widget.navigationShell.currentIndex;
    final uri = GoRouter.maybeOf(context)?.state.uri;
    final nextMode = _modeFor(selectedIndex, uri);
    if (nextMode != null && nextMode != _modes.mode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _modes.select(nextMode);
      });
    }

    final shell = KeyedSubtree(key: _bodyKey, child: widget.navigationShell);
    final banner = widget.statusBanner;
    final destinations = _visibleDestinations(context, uri, switcher);
    final modes = [
      for (final destination in destinations)
        if (destination.mode != null) destination,
    ];
    final settings = destinations.where((d) => d.mode == null).firstOrNull;
    final showModeButton = _preferences?.showModeButton ?? true;
    final showFab = !size.isExpanded && modes.length > 1 && showModeButton;
    final dockLeft = switcher != null
        ? switcher.fabEdge == ModeFabEdge.left
        : _preferences?.actionEdge == ActionEdge.leading;
    final body = NotificationListener<ScrollNotification>(
      onNotification: _handleScroll,
      child: AppBreadcrumbs(
        trail: PageTrail.branches[selectedIndex],
        child: banner == null
            ? shell
            : Column(
                children: [
                  banner,
                  Expanded(child: shell),
                ],
              ),
      ),
    );

    if (size.isExpanded) {
      return _expandedShell(
        destinations: destinations,
        selectedIndex: selectedIndex,
        uri: uri,
        body: body,
        extended: true,
      );
    }

    final padded = showFab
        ? Padding(
            key: const Key('mode-fab-clearance'),
            padding: const EdgeInsets.only(
              bottom: Material3Config.fabClearance,
            ),
            child: body,
          )
        : body;

    return Scaffold(
      body: Stack(
        children: [
          Column(
            children: [
              _CompactTopBar(
                settings: settings,
                settingsSelected: selectedIndex == 4 || selectedIndex == 3,
                onSettings: settings == null
                    ? null
                    : () => _selectMode(settings),
              ),
              Expanded(child: padded),
            ],
          ),
          if (_fabOpen)
            Positioned.fill(
              child: GestureDetector(
                onTap: () => setState(() => _fabOpen = false),
                child: ColoredBox(
                  color: Theme.of(
                    context,
                  ).colorScheme.scrim.withValues(alpha: 0.32),
                ),
              ),
            ),
          if (showFab)
            Positioned(
              left: dockLeft
                  ? (size.isCompact
                        ? Material3Config.spacing16
                        : Material3Config.spacing24)
                  : null,
              right: dockLeft
                  ? null
                  : (size.isCompact
                        ? Material3Config.spacing16
                        : Material3Config.spacing24),
              bottom: size.isCompact
                  ? Material3Config.spacing16
                  : Material3Config.spacing24,
              child: ModeFab(
                items: [
                  for (final destination in modes)
                    ModeFabItem(
                      id: destination.mode!.name,
                      icon: destination.icon,
                      selectedIcon: destination.selectedIcon,
                      label: destination.label,
                      secondary: destination.secondary,
                    ),
                ],
                selectedId: (nextMode ?? _modes.mode).name,
                peek: _peek,
                open: _fabOpen,
                dockLeft: dockLeft,
                onPeekTap: () => setState(() => _peek = false),
                onOpenChanged: (open) => setState(() {
                  _fabOpen = open;
                  if (open) _peek = false;
                }),
                onSelected: (id) {
                  final destination = modes
                      .where((item) => item.mode?.name == id)
                      .firstOrNull;
                  if (destination != null) _selectMode(destination);
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _expandedShell({
    required List<_ShellDestination> destinations,
    required int selectedIndex,
    required Uri? uri,
    required Widget body,
    required bool extended,
  }) {
    final primary = [
      for (final destination in destinations)
        if (destination.mode != null && !destination.secondary) destination,
    ];
    final more = [
      for (final destination in destinations)
        if (destination.secondary) destination,
    ];
    final footer = [
      for (final destination in destinations)
        if (destination.mode == null) destination,
    ];
    final all = [...primary, ...more, ...footer];
    final current = _currentDestination(destinations, selectedIndex, uri);
    final position = current == null ? -1 : all.indexOf(current);

    AppNavigationRailItem railItem(_ShellDestination item) =>
        AppNavigationRailItem(
          icon: item.icon,
          selectedIcon: item.selectedIcon,
          label: item.label,
        );

    return Scaffold(
      body: Row(
        children: [
          AppNavigationRail(
            selectedIndex: position,
            onDestinationSelected: (index) {
              if (index < 0 || index >= all.length) return;
              _selectMode(all[index]);
            },
            extended: extended,
            items: [for (final item in primary) railItem(item)],
            moreItems: [for (final item in more) railItem(item)],
            moreLabel: more.isEmpty ? null : 'modeFab.more'.tr(),
            footerItems: [for (final item in footer) railItem(item)],
            bottom: widget.taskBar,
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ],
      ),
    );
  }

  ShellModeId? _modeFor(int branch, Uri? uri) {
    if (branch == 1) return ShellModeId.inventory;
    if (branch == 2) return ShellModeId.shopping;
    if (branch == 3 || branch == 4) return null;
    final path = uri?.path ?? '';
    if (path.startsWith('/dashboard/activity')) return ShellModeId.activity;
    if (path.startsWith('/dashboard/registry')) return ShellModeId.catalog;
    if (path.startsWith('/dashboard/my-products')) {
      final status = uri?.queryParameters['status'];
      if (status == 'expiring' || status == 'expired') {
        return ShellModeId.expiry;
      }
    }
    return ShellModeId.dashboard;
  }

  _ShellDestination? _currentDestination(
    List<_ShellDestination> destinations,
    int branch,
    Uri? uri,
  ) {
    final mode = _modeFor(branch, uri);
    if (mode == null) {
      return destinations.where((d) => d.mode == null).firstOrNull;
    }
    return destinations.where((d) => d.mode == mode).firstOrNull;
  }

  List<_ShellDestination> _visibleDestinations(
    BuildContext context,
    Uri? uri,
    ModeSwitcherService? switcher,
  ) {
    bool offered(String? module) {
      if (module == null) return true;
      return _moduleOffered(context, module);
    }

    final extra = _usesProductionRoutes(uri);
    final available = [
      for (final destination in _destinations)
        if (offered(destination.module) && (extra || destination.path == null))
          destination,
    ];
    if (switcher == null) return available;
    final byMode = <String, _ShellDestination>{
      for (final destination in available)
        if (destination.mode case final mode?) mode.name: destination,
    };
    final visibleIds = switcher.visibleModes(
      offersUi: (module) => _moduleOffered(context, module),
    );
    return [
      for (final id in visibleIds) ?byMode[id],
      for (final destination in available)
        if (destination.mode == null) destination,
    ];
  }
}

class _CompactTopBar extends StatelessWidget {
  final _ShellDestination? settings;
  final bool settingsSelected;
  final VoidCallback? onSettings;

  const _CompactTopBar({
    required this.settings,
    required this.settingsSelected,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    if (settings == null) return const SizedBox.shrink();
    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.centerRight,
        child: IconButton(
          tooltip: settings!.label,
          onPressed: onSettings,
          icon: Icon(
            settingsSelected ? settings!.selectedIcon : settings!.icon,
          ),
        ),
      ),
    );
  }
}

String _destinationLabel(_ShellDestination destination) =>
    switch (destination.mode) {
      ShellModeId.dashboard => 'dashboard.title'.tr(),
      ShellModeId.shopping => 'dashboard.shoppingList'.tr(),
      ShellModeId.expiry => 'dashboard.expiry'.tr(),
      ShellModeId.inventory => 'dashboard.myInventory'.tr(),
      ShellModeId.activity => 'activity.title'.tr(),
      ShellModeId.catalog => 'dashboard.catalog'.tr(),
      null => 'settings.title'.tr(),
    };

class _ShellDestination {
  final ShellModeId? mode;
  final int branch;
  final String? path;
  final IconData icon;
  final IconData selectedIcon;
  final String? module;
  final bool secondary;

  const _ShellDestination({
    required this.mode,
    required this.branch,
    required this.icon,
    required this.selectedIcon,
    this.path,
    this.module,
    this.secondary = false,
  });

  String get label => _destinationLabel(this);
}

const _destinations = [
  _ShellDestination(
    mode: ShellModeId.dashboard,
    branch: 0,
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
  ),
  _ShellDestination(
    mode: ShellModeId.shopping,
    branch: 2,
    icon: Icons.shopping_cart_outlined,
    selectedIcon: Icons.shopping_cart,
    module: FeatureModuleIds.shoppingLists,
  ),
  _ShellDestination(
    mode: ShellModeId.expiry,
    branch: 0,
    path: '/dashboard/my-products?status=expiring&sort=expiry',
    icon: Icons.schedule,
    selectedIcon: Icons.schedule,
    module: FeatureModuleIds.expiryTracking,
  ),
  _ShellDestination(
    mode: ShellModeId.inventory,
    branch: 1,
    icon: Icons.inventory_2_outlined,
    selectedIcon: Icons.inventory_2,
    module: FeatureModuleIds.inventoryData,
  ),
  _ShellDestination(
    mode: ShellModeId.activity,
    branch: 0,
    path: '/dashboard/activity',
    icon: Icons.history,
    selectedIcon: Icons.history,
    module: FeatureModuleIds.activity,
    secondary: true,
  ),
  _ShellDestination(
    mode: ShellModeId.catalog,
    branch: 0,
    path: '/dashboard/registry',
    icon: Icons.public_outlined,
    selectedIcon: Icons.public,
    module: FeatureModuleIds.sharedCatalog,
    secondary: true,
  ),
  _ShellDestination(
    mode: null,
    branch: 4,
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
  ),
];

bool _usesProductionRoutes(Uri? uri) {
  final path = uri?.path ?? '';
  return path.startsWith('/dashboard') ||
      path.startsWith('/my-inventory') ||
      path.startsWith('/shopping-lists') ||
      path.startsWith('/settings') ||
      path.startsWith('/profile');
}

bool _moduleOffered(BuildContext context, String moduleId) {
  final scope = context
      .dependOnInheritedWidgetOfExactType<FeatureModuleScope>();
  if (scope == null) return true;
  final catalogId = moduleId == FeatureModuleIds.inventoryData
      ? FeatureModuleIds.inventory
      : moduleId;
  final present = scope.modules.modules.any(
    (module) => module.id == moduleId || module.id == catalogId,
  );
  if (!present) return false;
  return FeatureModuleScope.offersUi(context, moduleId);
}
