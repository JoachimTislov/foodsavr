import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

import 'package:foodsavr/routes/page_trail.dart';
import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import 'package:foodsavr/views/main_navigation_view.dart';
import 'package:foodsavr/widgets/common/app_navigation_rail.dart';
import 'package:foodsavr/widgets/common/lettmat_logo.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/widgets/settings/shorthand_toggles.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    await EasyLocalization.ensureInitialized();
  });

  AppModeCatalog bundledModes() =>
      AppModeCatalog.parse(File(appModeCatalogAsset).readAsStringSync());

  GoRouter buildRouter({
    FeatureModuleRegistry? modules,
    AppModeService? appModes,
    String initialLocation = '/a',
  }) => GoRouter(
    initialLocation: initialLocation,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) {
          final view = MainNavigationView(navigationShell: shell);
          if (modules == null) return view;
          return FeatureModuleScope(
            modules: modules,
            appModes: appModes,
            child: view,
          );
        },
        branches: [
          for (final (i, name) in ['a', 'b', 'c', 'd', 'e'].indexed)
            StatefulShellBranch(
              observers: [PageTrail.branches[i]],
              routes: [
                GoRoute(
                  path: '/$name',
                  builder: (context, state) => Text('page $name'),
                  routes: [
                    GoRoute(
                      path: 'sub',
                      builder: (context, state) => Text('sub $name'),
                    ),
                  ],
                ),
              ],
            ),
        ],
      ),
    ],
  );

  Future<void> pump(WidgetTester tester, double width, GoRouter router) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
  }

  testWidgets('compact width uses the bottom navigation bar', (tester) async {
    await pump(tester, 400, buildRouter());
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(AppNavigationRail), findsNothing);
  });

  testWidgets('medium width uses a collapsed navigation rail', (tester) async {
    await pump(tester, 700, buildRouter());
    expect(find.byType(NavigationBar), findsNothing);
    expect(
      tester.widget<AppNavigationRail>(find.byType(AppNavigationRail)).extended,
      isFalse,
    );
  });

  testWidgets('expanded width keeps a rail beside the content', (tester) async {
    await pump(tester, 1000, buildRouter());
    expect(find.byType(NavigationBar), findsNothing);
    final rail = tester.widget<AppNavigationRail>(
      find.byType(AppNavigationRail),
    );
    expect(rail.extended, isFalse);
  });

  testWidgets('wide expanded width extends the rail', (tester) async {
    await pump(tester, 1400, buildRouter());
    expect(
      tester.widget<AppNavigationRail>(find.byType(AppNavigationRail)).extended,
      isTrue,
    );
  });

  for (final width in [400.0, 700.0, 1400.0]) {
    testWidgets('selecting a destination switches branch at $width px', (
      tester,
    ) async {
      final router = buildRouter();
      await pump(tester, width, router);
      expect(find.text('page a'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.shopping_cart_outlined));
      await tester.pumpAndSettle();

      expect(router.routeInformationProvider.value.uri.path, '/c');
    });
  }

  testWidgets('branch state survives crossing a breakpoint', (tester) async {
    final router = buildRouter();
    await pump(tester, 400, router);
    await tester.tap(find.byIcon(Icons.inventory_2_outlined));
    await tester.pumpAndSettle();
    final page = tester.state(find.byType(Navigator).last);

    tester.view.physicalSize = const Size(1400, 900);
    await tester.pumpAndSettle();

    expect(find.byType(AppNavigationRail), findsOneWidget);
    expect(find.text('page b'), findsOneWidget);
    expect(tester.state(find.byType(Navigator).last), same(page));
  });

  testWidgets('rail destinations are exposed as tabs with selection', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester, 1000, buildRouter());

    final tabs = find.semantics.byPredicate(
      (node) => node.getSemanticsData().role == SemanticsRole.tab,
    );
    expect(tabs, findsNWidgets(3));
    expect(tabs.evaluate().first.getSemanticsData().label, 'dashboard.title');
    handle.dispose();
  });

  testWidgets('compact bar has four destinations and no task bar', (
    tester,
  ) async {
    await pump(tester, 400, buildRouter());

    expect(find.byType(NavigationDestination), findsNWidgets(4));
    expect(find.byIcon(Icons.person_outline), findsNothing);
    expect(find.byIcon(Icons.settings), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    expect(find.byType(LanguageTogglePill), findsNothing);
    expect(find.byType(ThemeTogglePill), findsNothing);
    expect(find.byIcon(Icons.logout), findsNothing);
  });

  testWidgets('only the extended rail shows the brand mark', (tester) async {
    await pump(tester, 1400, buildRouter());
    expect(find.byType(LettMatLogo), findsOneWidget);

    tester.view.physicalSize = const Size(900, 900);
    await tester.pumpAndSettle();
    expect(find.byType(LettMatLogo), findsNothing);
  });

  for (final width in [700.0, 1400.0]) {
    testWidgets('the rail footer opens settings at $width', (tester) async {
      final router = buildRouter();
      await pump(tester, width, router);
      expect(find.byType(NavigationDestination), findsNothing);
      expect(find.byTooltip('profile.title'), findsNothing);

      await tester.tap(find.byTooltip('settings.title'));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/e');
      expect(find.byIcon(Icons.settings), findsOneWidget);
    });
  }

  testWidgets('the wide shell shows a task bar when one is provided', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/a',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => MainNavigationView(
            navigationShell: shell,
            taskBar: const Text('task-bar'),
          ),
          branches: [
            for (final (i, name) in ['a', 'b', 'c', 'd', 'e'].indexed)
              StatefulShellBranch(
                observers: [PageTrail.branches[i]],
                routes: [
                  GoRoute(
                    path: '/$name',
                    builder: (context, state) => Text('page $name'),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await pump(tester, 1400, router);
    expect(find.text('task-bar'), findsOneWidget);

    tester.view.physicalSize = const Size(400, 900);
    await tester.pumpAndSettle();
    expect(find.text('task-bar'), findsNothing);
  });

  testWidgets('re-tapping the current destination pops pushed pages', (
    tester,
  ) async {
    await pump(tester, 400, buildRouter());

    unawaited(
      PageTrail.push<void>(
        tester.element(find.text('page a')),
        label: 'Detail',
        builder: (_) => const Text('detail page'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('detail page'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.home));
    await tester.pumpAndSettle();

    expect(find.text('detail page'), findsNothing);
    expect(find.text('page a'), findsOneWidget);
  });

  testWidgets('returning to a destination shows its root, not a sub-view', (
    tester,
  ) async {
    final router = buildRouter();
    await pump(tester, 400, router);

    router.go('/a/sub');
    await tester.pumpAndSettle();
    unawaited(
      PageTrail.push<void>(
        tester.element(find.text('sub a')),
        label: 'Detail',
        builder: (_) => const Text('detail page'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('detail page'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/e');

    await tester.tap(find.byIcon(Icons.home_outlined));
    await tester.pumpAndSettle();

    expect(router.routeInformationProvider.value.uri.path, '/a');
    expect(find.text('page a'), findsOneWidget);
    expect(find.text('sub a'), findsNothing);
    expect(find.text('detail page'), findsNothing);
  });

  testWidgets('a deep link into a sub-view opens that sub-view', (
    tester,
  ) async {
    final router = buildRouter(initialLocation: '/c/sub');
    await pump(tester, 400, router);

    expect(router.routeInformationProvider.value.uri.path, '/c/sub');
    expect(find.text('sub c'), findsOneWidget);
  });

  /// A catalog whose inventory module is switched off remotely.
  final withoutInventory = FeatureModuleRegistry(const [
    FeatureModule(
      id: FeatureModuleIds.inventoryData,
      dependencies: [],
      costClass: 'onDevice',
      entitlement: 'standard',
      userHideable: false,
      trialable: false,
      killSwitchable: false,
      status: 'built',
    ),
    FeatureModule(
      id: FeatureModuleIds.inventory,
      dependencies: [FeatureModuleIds.inventoryData],
      costClass: 'onDevice',
      entitlement: 'standard',
      userHideable: false,
      trialable: false,
      killSwitchable: true,
      remoteConfigKey: 'module_inventory',
      status: 'built',
    ),
    FeatureModule(
      id: FeatureModuleIds.shoppingLists,
      dependencies: [FeatureModuleIds.inventory],
      costClass: 'onDevice',
      entitlement: 'standard',
      userHideable: true,
      trialable: false,
      killSwitchable: true,
      remoteConfigKey: 'module_shopping_lists',
      status: 'built',
    ),
  ], remoteEnabled: (key) => key != 'module_inventory');

  /// A catalog whose shopping-lists module is switched off remotely.
  final withoutShoppingLists = FeatureModuleRegistry(const [
    FeatureModule(
      id: FeatureModuleIds.inventoryData,
      dependencies: [],
      costClass: 'onDevice',
      entitlement: 'standard',
      userHideable: false,
      trialable: false,
      killSwitchable: false,
      status: 'built',
    ),
    FeatureModule(
      id: FeatureModuleIds.inventory,
      dependencies: [FeatureModuleIds.inventoryData],
      costClass: 'onDevice',
      entitlement: 'standard',
      userHideable: false,
      trialable: false,
      killSwitchable: true,
      remoteConfigKey: 'module_inventory',
      status: 'built',
    ),
    FeatureModule(
      id: FeatureModuleIds.shoppingLists,
      dependencies: [FeatureModuleIds.inventory],
      costClass: 'onDevice',
      entitlement: 'standard',
      userHideable: true,
      trialable: false,
      killSwitchable: true,
      remoteConfigKey: 'module_shopping_lists',
      status: 'built',
    ),
  ], remoteEnabled: (key) => key != 'module_shopping_lists');

  for (final width in [400.0, 1400.0]) {
    testWidgets(
      'a disabled inventory keeps its destination and hides shopping lists at $width px',
      (tester) async {
        final router = buildRouter(modules: withoutInventory);
        await pump(tester, width, router);

        expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
        expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
        expect(find.byIcon(Icons.home), findsOneWidget);
        await tester.tap(find.byIcon(Icons.inventory_2_outlined).hitTestable());
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/b');
        await tester.tap(find.byIcon(Icons.settings_outlined).hitTestable());
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/e');
      },
    );

    testWidgets(
      'a disabled shopping list hides only its destination at $width px',
      (tester) async {
        final router = buildRouter(modules: withoutShoppingLists);
        await pump(tester, width, router);

        expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
        expect(find.byIcon(Icons.home), findsOneWidget);
        await tester.tap(find.byIcon(Icons.inventory_2_outlined));
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/b');
        expect(find.byIcon(Icons.inventory_2), findsOneWidget);

        await tester.tap(find.byIcon(Icons.settings_outlined).hitTestable());
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/e');
      },
    );
  }

  testWidgets(
    'the compact bar keeps inventory viewing and drops its dependent shopping list',
    (tester) async {
      await pump(tester, 400, buildRouter(modules: withoutInventory));

      expect(find.byType(NavigationDestination), findsNWidgets(3));
      expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
      expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
    },
  );

  testWidgets('the compact bar drops a disabled shopping list', (tester) async {
    await pump(tester, 400, buildRouter(modules: withoutShoppingLists));

    expect(find.byType(NavigationDestination), findsNWidgets(3));
  });

  testWidgets('expiry mode hides shopping and inventory destinations', (
    tester,
  ) async {
    final repository = InMemoryPreferencesRepository();
    final preferences = signedInPreferences(repository);
    addTearDown(preferences.dispose);
    final modes = AppModeService(bundledModes(), preferences);
    addTearDown(modes.dispose);
    await modes.applyMode('expiry');
    final resolver = bundledResolver(preferences);
    addTearDown(resolver.dispose);
    final registry = resolver.modules;

    await pump(tester, 400, buildRouter(modules: registry, appModes: modes));

    expect(find.byType(NavigationDestination), findsNWidgets(2));
    expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
    expect(find.byIcon(Icons.inventory_2_outlined), findsNothing);
    expect(registry.isEnabled(FeatureModuleIds.shoppingLists), isTrue);
    expect(registry.isEnabled(FeatureModuleIds.inventoryData), isTrue);
  });

  testWidgets(
    'a hidden shopping-list branch that is open marks no rail destination',
    (tester) async {
      await pump(
        tester,
        1400,
        buildRouter(modules: withoutShoppingLists, initialLocation: '/c'),
      );

      expect(find.text('page c'), findsOneWidget);
      expect(
        tester
            .widget<AppNavigationRail>(find.byType(AppNavigationRail))
            .selectedIndex,
        -1,
      );
    },
  );
}
