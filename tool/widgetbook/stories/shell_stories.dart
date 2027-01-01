import 'package:flutter/material.dart';
import 'package:foodsavr/constants/adaptive_layout.dart';
import 'package:foodsavr/routes/page_trail.dart';
import 'package:foodsavr/views/dashboard_view.dart';
import 'package:foodsavr/views/main_navigation_view.dart';
import 'package:foodsavr/views/settings_view.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:foodsavr/widgets/common/app_breadcrumbs.dart';
import 'package:foodsavr/widgets/common/app_navigation_rail.dart';
import 'package:foodsavr/widgets/common/mode_fab.dart';
import 'package:foodsavr/widgets/common/lettmat_logo.dart';
import 'package:foodsavr/widgets/settings/settings_task_bar.dart';
import 'package:go_router/go_router.dart';
import 'package:widgetbook/widgetbook.dart';

import '../addons/app_mode_knob.dart';
import '../addons/feature_module_knob.dart';
import '../fixtures/widgetbook_di.dart';
import '../frames/design_comparison_frame.dart';

import 'dashboard_stories.dart';

/// Baseline `WIDGETS` catalog for Shell, Navigation & Breadcrumbs (`design/WIDGETS.md §1`).
WidgetbookCategory buildShellStories() {
  return WidgetbookCategory(
    name: 'Shell',
    children: [
      WidgetbookComponent(
        name: 'MainNavigationView',
        useCases: [
          WidgetbookUseCase(
            name: 'Default Shell',
            builder: (context) {
              ensureWidgetbookDependencies();
              final mode = appModeKnob(context);
              final presetOverride = adr0008PresetOverrideKnob(context);
              final effectivePreset =
                  presetOverride ?? WidgetbookFeaturePresetScope.of(context);
              return WidgetbookScenarioHost(
                emptyAccount: effectivePreset.isEmptyAccount,
                child: FeatureModuleScopeOverrideIfNeeded(
                  preset: presetOverride,
                  child: DesignComparisonFrame(
                    widgetPath: 'lib/views/main_navigation_view.dart',
                    targetSubdir: 'modes/inventory',
                    child: _MainNavigationShellPreview(mode: mode),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'AppNavigationRail',
        useCases: [
          WidgetbookUseCase(
            name: 'Rail (Collapsed / Extended)',
            builder: (context) {
              ensureWidgetbookDependencies();
              final mode = appModeKnob(context);
              final isExpanded = WindowSize.of(context).isExpanded;
              final selected = mode.branchIndex.clamp(0, 3);
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/common/app_navigation_rail.dart',
                targetSubdir: 'modes/switcher-open',
                child: Scaffold(
                  body: Row(
                    children: [
                      AppNavigationRail(
                        extended: isExpanded,
                        selectedIndex: selected,
                        onDestinationSelected: (_) {},
                        items: const [
                          AppNavigationRailItem(
                            icon: Icons.home_outlined,
                            selectedIcon: Icons.home,
                            label: 'Dashboard',
                          ),
                          AppNavigationRailItem(
                            icon: Icons.inventory_2_outlined,
                            selectedIcon: Icons.inventory_2,
                            label: 'Inventory',
                          ),
                          AppNavigationRailItem(
                            icon: Icons.shopping_cart_outlined,
                            selectedIcon: Icons.shopping_cart,
                            label: 'Shopping',
                          ),
                        ],
                        footerItems: const [
                          AppNavigationRailItem(
                            icon: Icons.settings_outlined,
                            selectedIcon: Icons.settings,
                            label: 'Settings',
                          ),
                        ],
                        bottom: _ShellTaskBarPreview(extended: isExpanded),
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              'Active mode: ${mode.label}',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'ModeFab',
        useCases: [
          WidgetbookUseCase(
            name: 'Collapsed pill',
            builder: (context) {
              return const DesignComparisonFrame(
                widgetPath: 'lib/widgets/common/mode_fab.dart',
                targetSubdir: 'modes/switcher-open',
                child: Scaffold(
                  body: Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: ModeFab(
                        items: [
                          ModeFabItem(
                            id: 'dashboard',
                            icon: Icons.home_outlined,
                            selectedIcon: Icons.home,
                            label: 'Dashboard',
                          ),
                          ModeFabItem(
                            id: 'shopping',
                            icon: Icons.shopping_cart_outlined,
                            selectedIcon: Icons.shopping_cart,
                            label: 'Shopping',
                          ),
                          ModeFabItem(
                            id: 'inventory',
                            icon: Icons.inventory_2_outlined,
                            selectedIcon: Icons.inventory_2,
                            label: 'Inventory',
                          ),
                        ],
                        selectedId: 'shopping',
                        onSelected: _ignoreMode,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          WidgetbookUseCase(
            name: 'Open switcher menu (with hide action)',
            builder: (context) {
              return const DesignComparisonFrame(
                widgetPath: 'lib/widgets/common/mode_fab.dart',
                targetSubdir: 'modes/switcher-open',
                child: Scaffold(
                  body: Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: ModeFab(
                        items: [
                          ModeFabItem(
                            id: 'dashboard',
                            icon: Icons.home_outlined,
                            selectedIcon: Icons.home,
                            label: 'Dashboard',
                          ),
                          ModeFabItem(
                            id: 'shopping',
                            icon: Icons.shopping_cart_outlined,
                            selectedIcon: Icons.shopping_cart,
                            label: 'Shopping',
                          ),
                          ModeFabItem(
                            id: 'inventory',
                            icon: Icons.inventory_2_outlined,
                            selectedIcon: Icons.inventory_2,
                            label: 'Inventory',
                          ),
                        ],
                        selectedId: 'shopping',
                        open: true,
                        onSelected: _ignoreMode,
                        onHide: _ignoreHide,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'AppBreadcrumbs',
        useCases: [
          WidgetbookUseCase(
            name: 'Nested Trail',
            builder: (context) {
              final mode = appModeKnob(context);
              final samplePath = switch (mode) {
                WidgetbookAppMode.inventory => '/my-inventory',
                WidgetbookAppMode.expiry => '/my-inventory',
                WidgetbookAppMode.shopping => '/shopping-lists',
                WidgetbookAppMode.activity => '/dashboard/activity',
                WidgetbookAppMode.catalog => '/catalog',
                WidgetbookAppMode.freezerStock => '/my-inventory',
                WidgetbookAppMode.dashboard => '/settings/licenses',
              };
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/common/app_breadcrumbs.dart',
                targetSubdir: 'settings/mode-switcher/default',
                child: Scaffold(
                  body: AppBreadcrumbs(
                    pathOverride: samplePath,
                    onNavigate: (_) {},
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Card.outlined(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Route path: $samplePath',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  WindowSize.of(context).isCompact
                                      ? 'Compact windows show an inline trail when the path is nested.'
                                      : 'Medium and expanded windows show a full-width breadcrumb bar.',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'SettingsTaskBar',
        useCases: [
          WidgetbookUseCase(
            name: 'Wide bar (extended 256px rail)',
            builder: (context) {
              ensureWidgetbookDependencies();
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/settings/settings_task_bar.dart',
                targetSubdir: 'modes/inventory',
                child: Scaffold(
                  body: Align(
                    alignment: Alignment.bottomLeft,
                    child: SizedBox(
                      width: AppNavigationRail.extendedWidth,
                      child: SettingsTaskBar(
                        themeNotifier: getIt<ThemeNotifier>(),
                        onSignOut: (_) {},
                        extended: true,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          WidgetbookUseCase(
            name: 'Compact bar (collapsed 80px rail)',
            builder: (context) {
              ensureWidgetbookDependencies();
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/settings/settings_task_bar.dart',
                targetSubdir: 'modes/inventory',
                child: Scaffold(
                  body: Align(
                    alignment: Alignment.bottomLeft,
                    child: SizedBox(
                      width: AppNavigationRail.collapsedWidth,
                      child: SettingsTaskBar(
                        themeNotifier: getIt<ThemeNotifier>(),
                        onSignOut: (_) {},
                        extended: false,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'LettMatLogo',
        useCases: [
          WidgetbookUseCase(
            name: 'Rail Brand Mark',
            builder: (context) {
              return const DesignComparisonFrame(
                widgetPath: 'lib/widgets/common/lettmat_logo.dart',
                targetSubdir: 'modes/inventory',
                child: Scaffold(body: Center(child: LettMatLogo(size: 48))),
              );
            },
          ),
        ],
      ),
    ],
  );
}

void _ignoreMode(String _) {}

void _ignoreHide() {}

class _ShellTaskBarPreview extends StatelessWidget {
  const _ShellTaskBarPreview({this.extended = false});

  final bool extended;

  @override
  Widget build(BuildContext context) {
    return SettingsTaskBar(
      themeNotifier: getIt<ThemeNotifier>(),
      onSignOut: (_) {},
      extended: extended,
    );
  }
}

class _MainNavigationShellPreview extends StatefulWidget {
  const _MainNavigationShellPreview({required this.mode});

  final WidgetbookAppMode mode;

  @override
  State<_MainNavigationShellPreview> createState() =>
      _MainNavigationShellPreviewState();
}

class _MainNavigationShellPreviewState
    extends State<_MainNavigationShellPreview> {
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _router = GoRouter(
      initialLocation: _locationFor(widget.mode),
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, navigationShell) => MainNavigationView(
            navigationShell: navigationShell,
            taskBar: const _ShellTaskBarPreview(extended: true),
          ),
          branches: [
            StatefulShellBranch(
              observers: [PageTrail.branches[0]],
              routes: [
                GoRoute(
                  path: '/dashboard',
                  builder: (_, _) => const DashboardView(),
                  routes: [
                    GoRoute(
                      path: 'activity',
                      builder: (_, _) => const _ShellBranchPlaceholder(
                        title: 'Activity',
                        subtitle: 'Current /dashboard/activity route',
                      ),
                    ),
                    GoRoute(
                      path: 'registry',
                      builder: (_, _) => const _ShellBranchPlaceholder(
                        title: 'Catalog',
                        subtitle: 'Current /dashboard/registry route',
                      ),
                    ),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              observers: [PageTrail.branches[1]],
              routes: [
                GoRoute(
                  path: '/my-inventory',
                  builder: (_, _) => const _ShellBranchPlaceholder(
                    title: 'Inventory',
                    subtitle: 'MainNavigationView branch 1',
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              observers: [PageTrail.branches[2]],
              routes: [
                GoRoute(
                  path: '/shopping-lists',
                  builder: (_, _) => const _ShellBranchPlaceholder(
                    title: 'Shopping',
                    subtitle: 'MainNavigationView branch 2',
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              observers: [PageTrail.branches[3]],
              routes: [
                GoRoute(
                  path: '/profile',
                  builder: (_, _) => const _ShellBranchPlaceholder(
                    title: 'Activity & Catalog',
                    subtitle: 'MainNavigationView branch 3',
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              observers: [PageTrail.branches[4]],
              routes: [
                GoRoute(
                  path: '/settings',
                  builder: (_, _) => const SettingsView(),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  @override
  void didUpdateWidget(covariant _MainNavigationShellPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) {
      final nextLocation = _locationFor(widget.mode);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _router.go(nextLocation);
        }
      });
    }
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  static String _locationFor(WidgetbookAppMode mode) => switch (mode) {
    WidgetbookAppMode.dashboard => '/dashboard',
    WidgetbookAppMode.inventory ||
    WidgetbookAppMode.expiry ||
    WidgetbookAppMode.freezerStock => '/my-inventory',
    WidgetbookAppMode.shopping => '/shopping-lists',
    WidgetbookAppMode.activity => '/dashboard/activity',
    WidgetbookAppMode.catalog => '/dashboard/registry',
  };

  @override
  Widget build(BuildContext context) => Router.withConfig(config: _router);
}

class _ShellBranchPlaceholder extends StatelessWidget {
  const _ShellBranchPlaceholder({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}
