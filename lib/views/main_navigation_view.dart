import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../constants/adaptive_layout.dart';
import '../routes/page_trail.dart';
import '../services/feature_module_registry.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/app_navigation_rail.dart';
import '../platform/feature_modules/feature_module_scope.dart';

/// App shell: a bottom navigation bar on compact windows, and on wider ones a
/// navigation rail (labels beside the icons from
/// [AdaptiveLayout.extendedRailBreakpoint]) with settings as a slim button at
/// its bottom and [taskBar] above that button, and breadcrumbs above the
/// content.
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

  /// Maps a destination position among the shown [items] to its branch and
  /// opens that branch at its root, so no hidden sub-view is restored (#602).
  void _onDestinationSelected(List<_NavItem> items, int position) {
    final index = items[position].branch;
    PageTrail.branches[index].popTo(null);
    widget.navigationShell.goBranch(index, initialLocation: true);
  }

  @override
  Widget build(BuildContext context) {
    // `tr()` alone does not rebuild the labels on a language change.
    EasyLocalization.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final selectedIndex = widget.navigationShell.currentIndex;
    final shell = KeyedSubtree(key: _bodyKey, child: widget.navigationShell);
    final banner = widget.statusBanner;
    // A destination whose module is off is left out; its branch keeps its
    // index.
    bool shown(_NavItem item) => switch (item.module) {
      null => true,
      final module =>
        FeatureModuleScope.isEnabled(context, module) &&
            FeatureModuleScope.showsUi(context, module),
    };
    final items = [..._items.where(shown)];
    final footerItems = [..._footerItems.where(shown)];
    final all = [...items, ...footerItems];
    final position = all.indexWhere((item) => item.branch == selectedIndex);
    void onSelected(int position) => _onDestinationSelected(all, position);
    final body = AppBreadcrumbs(
      trail: PageTrail.branches[selectedIndex],
      child: banner == null
          ? shell
          : Column(
              children: [
                banner,
                Expanded(child: shell),
              ],
            ),
    );

    if (WindowSize.fromWidth(width).isCompact) {
      return Scaffold(
        body: body,
        bottomNavigationBar: NavigationBar(
          // The bar must mark a destination; the dashboard has no module.
          selectedIndex: position < 0 ? 0 : position,
          onDestinationSelected: onSelected,
          destinations: [
            for (final item in all)
              NavigationDestination(
                icon: Icon(item.icon),
                selectedIcon: Icon(item.selectedIcon),
                label: item.labelKey.tr(),
              ),
          ],
        ),
      );
    }

    AppNavigationRailItem railItem(_NavItem item) => AppNavigationRailItem(
      icon: item.icon,
      selectedIcon: item.selectedIcon,
      label: item.labelKey.tr(),
    );
    return Scaffold(
      body: Row(
        children: [
          AppNavigationRail(
            // Marks none while a hidden branch is open.
            selectedIndex: position,
            onDestinationSelected: onSelected,
            extended: width >= AdaptiveLayout.extendedRailBreakpoint,
            items: [for (final item in items) railItem(item)],
            footerItems: [for (final item in footerItems) railItem(item)],
            bottom: widget.taskBar,
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _NavItem {
  /// The [StatefulNavigationShell] branch the destination opens.
  final int branch;
  final IconData icon;
  final IconData selectedIcon;
  final String labelKey;

  /// The feature module the destination belongs to; null for app chrome.
  final String? module;

  const _NavItem(
    this.branch,
    this.icon,
    this.selectedIcon,
    this.labelKey, {
    this.module,
  });
}

/// The main destinations, in branch order.
const _items = [
  _NavItem(0, Icons.home_outlined, Icons.home, 'dashboard.title'),
  _NavItem(
    1,
    Icons.inventory_2_outlined,
    Icons.inventory_2,
    'dashboard.myInventory',
    module: FeatureModuleIds.inventoryData,
  ),
  _NavItem(
    2,
    Icons.shopping_cart_outlined,
    Icons.shopping_cart,
    'dashboard.shoppingList',
    module: FeatureModuleIds.shoppingLists,
  ),
];

/// Settings, the single entry after [_items]. Branch 3 stays the profile
/// route, which redirects into a settings sub-section, so it is not a
/// destination of its own.
const _footerItems = [
  _NavItem(4, Icons.settings_outlined, Icons.settings, 'settings.title'),
];
