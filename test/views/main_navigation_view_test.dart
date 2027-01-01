import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

import 'package:foodsavr/routes/page_trail.dart';
import 'package:foodsavr/models/mode_switcher_preferences.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/mode_switcher_preferences.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/views/main_navigation_view.dart';
import 'package:foodsavr/widgets/common/app_navigation_rail.dart';
import 'package:foodsavr/widgets/common/mode_fab.dart';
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

  Future<void> openMode(WidgetTester tester, IconData icon) async {
    if (find.byType(AppNavigationRail).evaluate().isEmpty) {
      await tester.tap(find.byKey(ModeFab.fabKey));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byIcon(icon).hitTestable().last);
    await tester.pumpAndSettle();
  }

  testWidgets('compact width uses ModeFab and no bottom bar or rail', (
    tester,
  ) async {
    await pump(tester, 400, buildRouter());
    expect(find.byType(ModeFab), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(AppNavigationRail), findsNothing);
    expect(find.byKey(const Key('mode-fab-clearance')), findsOneWidget);
  });

  testWidgets('medium width uses ModeFab and no rail', (tester) async {
    await pump(tester, 700, buildRouter());
    expect(find.byType(ModeFab), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(AppNavigationRail), findsNothing);
    expect(find.byKey(const Key('mode-fab-clearance')), findsOneWidget);
  });

  testWidgets('expanded width keeps a rail beside the content', (tester) async {
    await pump(tester, 1000, buildRouter());
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(ModeFab), findsNothing);
    final rail = tester.widget<AppNavigationRail>(
      find.byType(AppNavigationRail),
    );
    expect(rail.extended, isTrue);
  });

  testWidgets('wide expanded width extends the rail', (tester) async {
    await pump(tester, 1400, buildRouter());
    expect(
      tester.widget<AppNavigationRail>(find.byType(AppNavigationRail)).extended,
      isTrue,
    );
    expect(find.byType(ModeFab), findsNothing);
  });

  for (final width in [400.0, 700.0, 1400.0]) {
    testWidgets('selecting a destination switches branch at $width px', (
      tester,
    ) async {
      final router = buildRouter();
      await pump(tester, width, router);
      expect(find.text('page a'), findsOneWidget);

      await openMode(tester, Icons.shopping_cart_outlined);

      expect(router.routeInformationProvider.value.uri.path, '/c');
    });
  }

  testWidgets('branch state survives crossing a breakpoint', (tester) async {
    final router = buildRouter();
    await pump(tester, 400, router);
    await openMode(tester, Icons.inventory_2_outlined);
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

  testWidgets('compact shell has ModeFab, settings, and no task bar', (
    tester,
  ) async {
    await pump(tester, 400, buildRouter());

    expect(find.byType(ModeFab), findsOneWidget);
    expect(find.byType(NavigationDestination), findsNothing);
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
    expect(find.byType(LettMatLogo), findsOneWidget);

    tester.view.physicalSize = const Size(700, 900);
    await tester.pumpAndSettle();
    expect(find.byType(LettMatLogo), findsNothing);
  });

  for (final width in [400.0, 700.0, 1400.0]) {
    testWidgets('settings opens from the shell at $width', (tester) async {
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

    await openMode(tester, Icons.home);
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

    await openMode(tester, Icons.home);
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

        if (width < 840) {
          await tester.tap(find.byKey(ModeFab.fabKey));
          await tester.pumpAndSettle();
        }
        expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
        expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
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
        await openMode(tester, Icons.inventory_2_outlined);
        expect(router.routeInformationProvider.value.uri.path, '/b');
        expect(find.byIcon(Icons.inventory_2), findsOneWidget);

        await tester.tap(find.byIcon(Icons.settings_outlined).hitTestable());
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/e');
      },
    );
  }

  testWidgets(
    'the compact FAB keeps inventory viewing and drops its dependent shopping list',
    (tester) async {
      await pump(tester, 400, buildRouter(modules: withoutInventory));

      expect(find.byType(ModeFab), findsOneWidget);
      await tester.tap(find.byKey(ModeFab.fabKey));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
      expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
    },
  );

  testWidgets('the compact FAB drops a disabled shopping list', (tester) async {
    await pump(tester, 400, buildRouter(modules: withoutShoppingLists));

    expect(find.byType(ModeFab), findsOneWidget);
    await tester.tap(find.byKey(ModeFab.fabKey));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
    expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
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

    expect(find.byType(ModeFab), findsNothing);
    expect(find.byKey(const Key('mode-fab-clearance')), findsNothing);
    expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
    expect(find.byIcon(Icons.inventory_2_outlined), findsNothing);
    expect(registry.isEnabled(FeatureModuleIds.shoppingLists), isTrue);
    expect(registry.isEnabled(FeatureModuleIds.inventoryData), isTrue);
  });

  testWidgets('Show mode button off hides ModeFab and its clearance', (
    tester,
  ) async {
    await getIt.reset();
    final repository = InMemoryPreferencesRepository();
    final preferences = signedInPreferences(repository);
    addTearDown(() async {
      preferences.dispose();
      await getIt.reset();
    });
    getIt.registerSingleton<PreferencesController>(preferences);
    await preferences.setShowModeButton(false);

    await pump(tester, 400, buildRouter());

    expect(find.byType(ModeFab), findsNothing);
    expect(find.byKey(const Key('mode-fab-clearance')), findsNothing);
    expect(find.byTooltip('settings.title'), findsOneWidget);
  });

  testWidgets('hiding ModeFab from its own menu persists and restores', (
    tester,
  ) async {
    await getIt.reset();
    final repository = InMemoryPreferencesRepository();
    final preferences = signedInPreferences(repository);
    final switcher = ModeSwitcherService(preferences);
    getIt.registerSingleton<PreferencesController>(preferences);
    getIt.registerSingleton<ModeSwitcherService>(switcher);
    addTearDown(() async {
      switcher.dispose();
      preferences.dispose();
      await getIt.reset();
    });

    await pump(tester, 400, buildRouter());
    expect(find.byType(ModeFab), findsOneWidget);

    await tester.tap(find.byKey(ModeFab.fabKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ModeFab.hideKey));
    await tester.pumpAndSettle();

    expect(preferences.showModeButton, isFalse);
    expect(switcher.showModeButton, isFalse);
    expect(find.byType(ModeFab), findsNothing);
    expect(find.byKey(const Key('mode-fab-clearance')), findsNothing);

    await switcher.setShowModeButton(true);
    await tester.pumpAndSettle();
    expect(find.byType(ModeFab), findsOneWidget);
    expect(find.byKey(const Key('mode-fab-clearance')), findsOneWidget);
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

  testWidgets('scrolling down tucks ModeFab to a peek without shifting rows', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/a',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) =>
              MainNavigationView(navigationShell: shell),
          branches: [
            for (final (i, name) in ['a', 'b', 'c', 'd', 'e'].indexed)
              StatefulShellBranch(
                observers: [PageTrail.branches[i]],
                routes: [
                  GoRoute(
                    path: '/$name',
                    builder: (context, state) => ListView(
                      children: [
                        for (var row = 0; row < 40; row++)
                          SizedBox(height: 56, child: Text('row $row')),
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await pump(tester, 400, router);

    final row = tester.getTopLeft(find.text('row 8'));
    expect(tester.getSize(find.byKey(ModeFab.fabKey)).width, greaterThan(48));

    await tester.drag(find.byType(ListView), const Offset(0, -240));
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byKey(ModeFab.fabKey)).width, ModeFab.peekSize);
    expect(tester.getTopLeft(find.text('row 8')).dx, row.dx);

    await tester.tap(find.byKey(ModeFab.fabKey));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(ModeFab.fabKey)).width, greaterThan(48));
  });

  testWidgets('mode switcher order, toggles, and FAB edge update ModeFab', (
    tester,
  ) async {
    await getIt.reset();
    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    final switcher = ModeSwitcherService(preferences);
    getIt.registerSingleton<PreferencesController>(preferences);
    getIt.registerSingleton<ModeSwitcherService>(switcher);
    addTearDown(() async {
      switcher.dispose();
      preferences.dispose();
      await getIt.reset();
    });

    await pump(tester, 400, buildRouter());
    expect(
      tester.widget<ModeFab>(find.byType(ModeFab)).items.map((i) => i.id),
      [ShellModeIds.dashboard, ShellModeIds.shopping, ShellModeIds.inventory],
    );
    expect(tester.widget<ModeFab>(find.byType(ModeFab)).dockLeft, isFalse);

    await switcher.setEnabled(ShellModeIds.shopping, false);
    await switcher.setFabEdge(ModeFabEdge.left);
    await tester.pumpAndSettle();
    expect(
      tester.widget<ModeFab>(find.byType(ModeFab)).items.map((i) => i.id),
      [ShellModeIds.dashboard, ShellModeIds.inventory],
    );
    expect(tester.widget<ModeFab>(find.byType(ModeFab)).dockLeft, isTrue);

    await switcher.setEnabled(ShellModeIds.shopping, true);
    await switcher.move(ShellModeIds.inventory, -1);
    await switcher.move(ShellModeIds.inventory, -1);
    await tester.pumpAndSettle();
    expect(
      tester.widget<ModeFab>(find.byType(ModeFab)).items.map((i) => i.id),
      [ShellModeIds.dashboard, ShellModeIds.inventory, ShellModeIds.shopping],
    );
  });

  testWidgets('one remaining mode hides Dashboard on the rail', (tester) async {
    await getIt.reset();
    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    final switcher = ModeSwitcherService(preferences);
    getIt.registerSingleton<PreferencesController>(preferences);
    getIt.registerSingleton<ModeSwitcherService>(switcher);
    addTearDown(() async {
      switcher.dispose();
      preferences.dispose();
      await getIt.reset();
    });

    await switcher.setEnabled(ShellModeIds.shopping, false);
    await switcher.setEnabled(ShellModeIds.expiry, false);
    await switcher.setEnabled(ShellModeIds.products, false);
    await pump(tester, 1400, buildRouter());

    expect(find.byIcon(Icons.home), findsNothing);
    expect(find.byIcon(Icons.home_outlined), findsNothing);
    expect(
      find.byIcon(Icons.inventory_2).evaluate().isNotEmpty ||
          find.byIcon(Icons.inventory_2_outlined).evaluate().isNotEmpty,
      isTrue,
    );
    expect(switcher.preferences.activeModes, [ShellModeIds.inventory]);
  });

  for (final width in [400.0, 700.0]) {
    testWidgets(
      'settings icon and ModeFab float over a full-window body at $width px',
      (tester) async {
        final router = GoRouter(
          initialLocation: '/a',
          routes: [
            StatefulShellRoute.indexedStack(
              builder: (context, state, shell) =>
                  MainNavigationView(navigationShell: shell),
              branches: [
                for (final (i, name) in ['a', 'b', 'c', 'd', 'e'].indexed)
                  StatefulShellBranch(
                    observers: [PageTrail.branches[i]],
                    routes: [
                      GoRoute(
                        path: '/$name',
                        builder: (_, _) => const ColoredBox(
                          color: Colors.red,
                          key: Key('branch-body'),
                          child: SizedBox.expand(),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);
        await pump(tester, width, router);

        // No blocking top or lower bar exists in the shell.
        expect(find.byType(AppBar), findsNothing);
        expect(find.byType(NavigationBar), findsNothing);
        expect(find.byType(BottomNavigationBar), findsNothing);

        // Both controls are floating overlays inside the shell Stack.
        expect(
          find.descendant(
            of: find.byType(Stack),
            matching: find.byKey(ModeFab.fabKey),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(Stack),
            matching: find.byKey(const Key('settings-fab')),
          ),
          findsOneWidget,
        );

        // The main view is not blocked by a top/lower bar: on compact the
        // body starts at the very top (no top bar); on medium only the
        // designed breadcrumb bar sits above it. Either way the body stays
        // inside the window and is never obscured by an overlay bar.
        final bodyRect = tester.getRect(find.byKey(const Key('branch-body')));
        expect(bodyRect.top, greaterThanOrEqualTo(0));
        expect(bodyRect.top, lessThan(48));
        expect(bodyRect.bottom, lessThanOrEqualTo(900));
        if (width < 600) {
          // Compact has no top bar at all: the body starts at the top edge.
          expect(bodyRect.top, 0);
        }
      },
    );
  }

  testWidgets('the floating settings icon stays when the ModeFab is hidden', (
    tester,
  ) async {
    await getIt.reset();
    final repository = InMemoryPreferencesRepository();
    final preferences = signedInPreferences(repository);
    addTearDown(() async {
      preferences.dispose();
      await getIt.reset();
    });
    getIt.registerSingleton<PreferencesController>(preferences);
    await preferences.setShowModeButton(false);

    await pump(tester, 400, buildRouter());

    expect(find.byType(ModeFab), findsNothing);
    expect(find.byKey(const Key('settings-fab')), findsOneWidget);
    expect(find.byTooltip('settings.title'), findsOneWidget);
  });
}
