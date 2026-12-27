import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/app/routes.dart';
import 'package:foodsavr/routes/page_trail.dart';
import 'package:foodsavr/utils/app_theme.dart';
import 'package:foodsavr/utils/platform_capabilities.dart';
import 'package:foodsavr/widgets/common/app_breadcrumbs.dart';
import 'package:foodsavr/widgets/settings/settings_section_id.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_translation_loader.dart';

void main() {
  late TestTranslationLoader translations;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    translations = TestTranslationLoader();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
  });

  tearDown(() {
    PlatformCapabilities.testSignalsOverride = null;
  });

  test(
    'resolveBreadcrumbs maps known segments to existing translation keys',
    () {
      final transfer = AppBreadcrumbs.resolveBreadcrumbs('/dashboard/transfer');
      expect(transfer.map((e) => e.path), [
        '/dashboard',
        '/dashboard/transfer',
      ]);
      expect(transfer.map((e) => e.translationKey), [
        'dashboard.title',
        'transfer.title',
      ]);

      final integrations = AppBreadcrumbs.resolveBreadcrumbs(
        '/settings/web-view',
      );
      expect(integrations.map((e) => e.path), [
        '/dashboard',
        '/settings',
        '/settings/web-view',
      ]);
      expect(integrations.map((e) => e.translationKey), [
        'dashboard.title',
        'settings.title',
        'settings.integrations.title',
      ]);

      final dashboardPages = AppBreadcrumbs.resolveBreadcrumbs(
        '/dashboard/registry',
      );
      expect(dashboardPages.last.translationKey, 'breadcrumbs.catalog');
      expect(
        AppBreadcrumbs.resolveBreadcrumbs(
          '/dashboard/my-products',
        ).last.translationKey,
        'product.all_products',
      );
      expect(
        AppBreadcrumbs.resolveBreadcrumbs(
          '/dashboard/receipts',
        ).last.translationKey,
        'receipt.listTitle',
      );

      final products = AppBreadcrumbs.resolveBreadcrumbs('/products');
      expect(products.single.translationKey, 'product.all_products');

      expect(
        AppBreadcrumbs.resolveBreadcrumbs('/import').single.translationKey,
        'importView.title',
      );
      expect(
        AppBreadcrumbs.resolveBreadcrumbs('/cards').single.translationKey,
        'loyaltyCards.title',
      );

      final custom = AppBreadcrumbs.resolveBreadcrumbs(
        '/dashboard/custom-view',
      );
      expect(custom.last.translationKey, isNull);
      expect(custom.last.fallbackLabel, 'Custom View');

      expect(
        AppBreadcrumbs.resolveBreadcrumbs('/dashboard').single.translationKey,
        'dashboard.title',
      );
      expect(
        AppBreadcrumbs.resolveBreadcrumbs(
          '/my-inventory',
        ).map((e) => e.translationKey),
        ['dashboard.title', 'breadcrumbs.inventory'],
      );
      expect(
        AppBreadcrumbs.resolveBreadcrumbs(
          '/catalog',
        ).map((e) => e.translationKey),
        ['dashboard.title', 'breadcrumbs.catalog'],
      );
      expect(
        AppBreadcrumbs.resolveBreadcrumbs(
          '/dashboard/catalog',
        ).last.translationKey,
        'breadcrumbs.catalog',
      );
      expect(
        AppBreadcrumbs.resolveBreadcrumbs('/my-data').single.translationKey,
        'breadcrumbs.myData',
      );
      expect(
        AppBreadcrumbs.resolveBreadcrumbs(
          '/settings/licenses',
        ).map((e) => e.translationKey),
        ['dashboard.title', 'settings.title', 'settings.licenses.title'],
      );
      expect(
        AppBreadcrumbs.resolveBreadcrumbs(
          '/settings/mode-switcher',
        ).last.translationKey,
        'breadcrumbs.modeSwitcher',
      );
      expect(
        AppBreadcrumbs.resolveBreadcrumbs(
          '/settings/catalog',
        ).last.translationKey,
        'settings.catalogReview.section',
      );

      for (final section in SettingsSectionId.values) {
        final crumbs = AppBreadcrumbs.resolveBreadcrumbs(
          '/settings/${section.path}',
        );
        expect(crumbs.first.translationKey, 'dashboard.title');
        expect(crumbs[1].translationKey, 'settings.title');
        expect(
          crumbs.last.translationKey,
          isNotNull,
          reason: 'Missing breadcrumb translation key for ${section.path}',
        );
        expect(crumbs.last.resolveLabel(), section.label);
      }
    },
  );

  Widget wrapWithLocalization(Widget child) => EasyLocalization(
    supportedLocales: const [Locale('en')],
    startLocale: const Locale('en'),
    saveLocale: false,
    path: 'assets/translations',
    assetLoader: translations,
    child: child,
  );

  testWidgets(
    'wide viewport shows clickable ancestor breadcrumb with dark link style and hover underline',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      String? navigatedPath;
      await tester.pumpWidget(
        wrapWithLocalization(
          Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: AppBreadcrumbs(
                  pathOverride: '/dashboard/transfer',
                  onNavigate: (path) => navigatedPath = path,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Dashboard'), findsOneWidget);
      expect(find.text('Transfer Inventory'), findsOneWidget);

      final ancestorText = tester.widget<Text>(find.text('Dashboard'));
      expect(ancestorText.style?.color, AppTheme.lightLinkColor);
      expect(ancestorText.style?.decoration, TextDecoration.none);

      // Hover over ancestor link reveals underline and darker hover color
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.text('Dashboard')));
      await tester.pumpAndSettle();

      final hoveredText = tester.widget<Text>(find.text('Dashboard'));
      expect(hoveredText.style?.color, AppTheme.lightLinkHoverColor);
      expect(hoveredText.style?.decoration, TextDecoration.underline);

      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.text('Dashboard')),
        isSemantics(
          label: 'Back to Dashboard',
          isButton: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();

      await tester.tap(find.text('Dashboard'));
      await tester.pumpAndSettle();
      expect(navigatedPath, '/dashboard');
    },
  );

  GoRouter shellRouter() => GoRouter(
    initialLocation: '/settings',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) =>
            Scaffold(body: AppBreadcrumbs(child: shell)),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const Text('Settings Root'),
                routes: [
                  GoRoute(
                    path: 'web-view',
                    builder: (context, state) =>
                        const Text('Integrations Page'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/legal/terms',
        pageBuilder: (context, state) =>
            const MaterialPage(fullscreenDialog: true, child: SizedBox()),
      ),
    ],
  );

  Future<void> pumpRouter(WidgetTester tester, GoRouter router) async {
    await tester.pumpWidget(
      wrapWithLocalization(
        Builder(
          builder: (context) => MaterialApp.router(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: AppTheme.lightTheme,
            routerConfig: router,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final navigation in ['go', 'push']) {
    testWidgets('wide breadcrumbs follow $navigation inside the shell', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = shellRouter();
      addTearDown(router.dispose);
      await pumpRouter(tester, router);

      // Settings is a Dashboard child, so the root trail is Dashboard › Settings.
      expect(find.text('Dashboard'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);

      if (navigation == 'go') {
        router.go('/settings/web-view');
      } else {
        unawaited(router.push<void>('/settings/web-view'));
      }
      await tester.pumpAndSettle();

      expect(find.text('Integrations Page'), findsOneWidget);
      expect(find.text('Dashboard'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Grocery integrations'), findsOneWidget);

      // A root-level modal does not replace the trail underneath.
      unawaited(router.push<void>('/legal/terms'));
      await tester.pumpAndSettle();
      expect(
        AppBreadcrumbs.shellPath(router.routerDelegate.currentConfiguration),
        '/settings/web-view',
      );
      router.pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      expect(find.text('Settings Root'), findsOneWidget);
      expect(find.text('Dashboard'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      expect(router.state.uri.path, '/settings');
    });
  }

  testWidgets(
    'compact nested viewport shows an inline trail and no back button',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = shellRouter();
      addTearDown(router.dispose);
      await pumpRouter(tester, router);

      router.go('/settings/web-view');
      await tester.pumpAndSettle();

      expect(find.text('Integrations Page'), findsOneWidget);
      expect(find.text('Dashboard'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Grocery integrations'), findsOneWidget);
      expect(find.byType(Divider), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    },
  );

  testWidgets('the bar consumes the top inset of the content below', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);

    late double childTopInset;
    Widget build(String path) => wrapWithLocalization(
      MaterialApp(
        home: AppBreadcrumbs(
          pathOverride: path,
          child: Builder(
            builder: (context) {
              childTopInset = MediaQuery.paddingOf(context).top;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );

    await tester.pumpWidget(build('/dashboard'));
    await tester.pumpAndSettle();
    expect(childTopInset, 0);

    await tester.pumpWidget(build('/settings/web-view'));
    await tester.pumpAndSettle();
    expect(childTopInset, 0);
  });

  testWidgets('pushed pages appear as crumbs and pop when tapped', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final trail = PageTrail();
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      wrapWithLocalization(
        Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            navigatorKey: navigatorKey,
            navigatorObservers: [trail],
            builder: (context, child) => AppBreadcrumbs(
              pathOverride: '/my-inventory',
              onNavigate: (_) {},
              trail: trail,
              child: child!,
            ),
            home: const Text('Inventory Root'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Inventory'), findsOneWidget);

    final context = navigatorKey.currentContext!;
    unawaited(
      PageTrail.push<void>(
        context,
        label: 'Pantry',
        builder: (_) => const Text('Pantry Page'),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      PageTrail.push<void>(
        context,
        label: 'Milk',
        builder: (_) => const Text('Milk Page'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Inventory'), findsOneWidget);
    expect(find.text('Pantry'), findsOneWidget);
    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Milk Page'), findsOneWidget);

    await tester.tap(find.text('Pantry'));
    await tester.pumpAndSettle();

    expect(find.text('Pantry Page'), findsOneWidget);
    expect(find.text('Milk Page'), findsNothing);
    expect(trail.routes.last.settings.name, 'Pantry');
  });

  testWidgets('settings root redirect shows breadcrumbs on split windows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final router = GoRouter(
      initialLocation: '/settings',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) =>
              Scaffold(body: AppBreadcrumbs(child: shell)),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/settings',
                  redirect: settingsRootRedirect,
                  builder: (context, state) => const Text('Settings hub'),
                  routes: [
                    GoRoute(
                      path: 'functionality',
                      builder: (context, state) =>
                          const Text('Functionality detail'),
                    ),
                    GoRoute(
                      path: 'profile',
                      builder: (context, state) => const Text('Profile detail'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    await pumpRouter(tester, router);
    expect(router.state.uri.path, '/settings/functionality');
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Functionality'), findsOneWidget);

    router.go('/settings/profile');
    await tester.pumpAndSettle();
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Back to Settings'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Back to Settings'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/settings/functionality');
    semantics.dispose();
  });

  testWidgets('compact windows keep /settings until navigation crosses split', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final router = GoRouter(
      initialLocation: '/settings',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) =>
              Scaffold(body: AppBreadcrumbs(child: shell)),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/settings',
                  redirect: settingsRootRedirect,
                  builder: (context, state) => const Text('Settings hub'),
                  routes: [
                    GoRoute(
                      path: 'functionality',
                      builder: (context, state) =>
                          const Text('Functionality detail'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    await pumpRouter(tester, router);
    expect(router.state.uri.path, '/settings');
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Functionality'), findsNothing);

    tester.view.physicalSize = const Size(1200, 800);
    router.go('/settings');
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/settings/functionality');
    expect(find.text('Functionality'), findsOneWidget);
  });

  Future<void> pumpPath(
    WidgetTester tester,
    String path, {
    required Size size,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapWithLocalization(
        Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: AppBreadcrumbs(
                pathOverride: path,
                onNavigate: (_) {},
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final size in [const Size(768, 1024), const Size(1280, 800)]) {
    testWidgets(
      'medium and expanded ${size.width.toInt()}px show a full-width bar',
      (tester) async {
        await pumpPath(tester, '/my-inventory', size: size);

        expect(find.text('Dashboard'), findsOneWidget);
        expect(find.text('Inventory'), findsOneWidget);
        expect(find.byType(Divider), findsOneWidget);

        final divider = tester.widget<Divider>(find.byType(Divider));
        expect(divider.height, 1);
        expect(tester.getSize(find.byType(Divider)).width, size.width);

        final barTop = tester.getTopLeft(find.byType(AppBreadcrumbs)).dy;
        final barBottom = tester.getRect(find.byType(Divider)).bottom;
        expect(barBottom - barTop, greaterThanOrEqualTo(40));

        final ancestorText = tester.widget<Text>(find.text('Dashboard'));
        expect(ancestorText.style?.decoration, TextDecoration.none);

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await gesture.moveTo(tester.getCenter(find.text('Dashboard')));
        await tester.pumpAndSettle();

        final hoveredText = tester.widget<Text>(find.text('Dashboard'));
        expect(hoveredText.style?.decoration, TextDecoration.underline);

        await gesture.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.text('Dashboard')).style?.decoration,
          TextDecoration.none,
        );

        final inkWell = tester.widget<InkWell>(
          find.ancestor(
            of: find.text('Dashboard'),
            matching: find.byType(InkWell),
          ),
        );
        inkWell.onFocusChange?.call(true);
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.text('Dashboard')).style?.decoration,
          TextDecoration.underline,
        );
      },
    );
  }

  testWidgets(
    'compact root hides the trail and nested paths stay on one line',
    (tester) async {
      await pumpPath(tester, '/dashboard', size: const Size(390, 844));
      expect(find.text('Dashboard'), findsNothing);
      expect(find.byType(Divider), findsNothing);

      await pumpPath(tester, '/settings/licenses', size: const Size(390, 844));
      expect(find.text('Dashboard'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Open-source licenses'), findsOneWidget);
      expect(find.byType(Divider), findsNothing);

      final dashboardY = tester.getTopLeft(find.text('Dashboard')).dy;
      final settingsY = tester.getTopLeft(find.text('Settings')).dy;
      final licensesY = tester.getTopLeft(find.text('Open-source licenses')).dy;
      expect(settingsY, closeTo(dashboardY, 1));
      expect(licensesY, closeTo(dashboardY, 1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('root labels resolve for Catalog and My data', (tester) async {
    await pumpPath(tester, '/catalog', size: const Size(768, 1024));
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Catalog'), findsOneWidget);

    await pumpPath(tester, '/my-data', size: const Size(1280, 800));
    expect(find.text('My data'), findsOneWidget);
    expect(find.text('Dashboard'), findsNothing);
  });
}
