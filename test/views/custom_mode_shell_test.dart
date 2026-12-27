import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/custom_mode.dart';
import 'package:foodsavr/routes/page_trail.dart';
import 'package:foodsavr/services/mode_switcher_preferences.dart';
import 'package:foodsavr/views/main_navigation_view.dart';
import 'package:foodsavr/widgets/common/app_breadcrumbs.dart';
import 'package:foodsavr/widgets/common/app_navigation_rail.dart';
import 'package:foodsavr/widgets/common/mode_fab.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../helpers/test_translation_loader.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    await EasyLocalization.ensureInitialized();
  });

  late ModeSwitcherService modes;

  setUp(() {
    modes = ModeSwitcherService(
      signedInPreferences(InMemoryPreferencesRepository()),
    );
  });

  tearDown(() => modes.dispose());

  GoRouter buildRouter() => GoRouter(
    initialLocation: '/dashboard',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) =>
            MainNavigationView(navigationShell: shell, modes: modes),
        branches: [
          for (final (i, path) in [
            '/dashboard',
            '/my-inventory',
            '/shopping-lists',
            '/profile',
            '/settings',
          ].indexed)
            StatefulShellBranch(
              observers: [PageTrail.branches[i]],
              routes: [
                GoRoute(
                  path: path,
                  builder: (context, state) => Text('page $path'),
                ),
              ],
            ),
        ],
      ),
    ],
  );

  Future<void> pump(WidgetTester tester, double width) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final translations = TestTranslationLoader();
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        startLocale: const Locale('en'),
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: translations,
        child: Builder(
          builder: (context) => MaterialApp.router(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            routerConfig: buildRouter(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('creating a custom mode updates ModeFab, rail, and breadcrumbs', (
    tester,
  ) async {
    await modes.addCustomMode(
      name: 'Freezer stock',
      baseView: CustomModeBaseView.inventory,
      icon: 'ac_unit',
    );

    await pump(tester, 400);
    expect(find.byType(ModeFab), findsOneWidget);
    expect(find.text('Freezer stock'), findsWidgets);
    expect(find.byType(AppBreadcrumbs), findsOneWidget);
    expect(find.text('Dashboard'), findsWidgets);
    expect(find.text('Freezer stock'), findsWidgets);

    await pump(tester, 1000);
    expect(find.byType(AppNavigationRail), findsOneWidget);
    expect(find.text('Freezer stock'), findsWidgets);
    expect(find.text('Dashboard'), findsWidgets);
  });
}
