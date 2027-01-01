import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:foodsavr/widgets/common/app_navigation_rail.dart';
import 'package:foodsavr/widgets/settings/settings_task_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../helpers/test_translation_loader.dart';
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TestTranslationLoader translations;

  setUp(() async {
    await setUpSettingsWidgetTest();
    translations = TestTranslationLoader();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Future<ThemeNotifier> newNotifier() async => ThemeNotifier(
    await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: {ThemeNotifier.kThemeModeKey},
      ),
    ),
  );

  Future<void> pumpBar(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en'), Locale('nb')],
        startLocale: const Locale('en'),
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: translations,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: Scaffold(body: child),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Rect controlRect(WidgetTester tester, Finder finder) => tester.getRect(
    find
        .ancestor(
          of: find.descendant(
            of: find.byType(SettingsTaskBar),
            matching: finder,
          ),
          matching: find.byType(IconButton),
        )
        .first,
  );

  testWidgets('the wide bar lays language, theme and sign-out out in a '
      'horizontal row spanning the rail width', (tester) async {
    final notifier = await newNotifier();
    await pumpBar(
      tester,
      Align(
        alignment: Alignment.bottomLeft,
        child: SizedBox(
          width: AppNavigationRail.extendedWidth,
          child: SettingsTaskBar(
            themeNotifier: notifier,
            onSignOut: (_) {},
            extended: true,
          ),
        ),
      ),
    );

    final bar = find.byType(SettingsTaskBar);
    expect(
      find.descendant(of: bar, matching: find.byType(Row)),
      findsOneWidget,
    );

    final language = controlRect(tester, find.byTooltip('Switch language'));
    final theme = controlRect(tester, find.byIcon(Icons.brightness_auto));
    final logout = controlRect(tester, find.byTooltip('Sign Out'));

    // One horizontal band, ordered left to right and spanning the bar.
    expect(language.center.dy, theme.center.dy);
    expect(theme.center.dy, logout.center.dy);
    expect(language.center.dx, lessThan(theme.center.dx));
    expect(theme.center.dx, lessThan(logout.center.dx));
    final barRect = tester.getRect(bar);
    expect(language.left, closeTo(barRect.left, 1));
    expect(logout.right, closeTo(barRect.right, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the compact bar stacks the controls centered without overflow', (
    tester,
  ) async {
    final notifier = await newNotifier();
    await pumpBar(
      tester,
      Align(
        alignment: Alignment.bottomLeft,
        child: SizedBox(
          width: AppNavigationRail.collapsedWidth,
          child: SettingsTaskBar(
            themeNotifier: notifier,
            onSignOut: (_) {},
            extended: false,
          ),
        ),
      ),
    );

    final language = controlRect(tester, find.byTooltip('Switch language'));
    final theme = controlRect(tester, find.byIcon(Icons.brightness_auto));
    final logout = controlRect(tester, find.byTooltip('Sign Out'));

    // One vertical stack, centered on the collapsed rail's axis.
    expect(language.center.dx, closeTo(theme.center.dx, 0.5));
    expect(theme.center.dx, closeTo(logout.center.dx, 0.5));
    expect(language.center.dy, lessThan(theme.center.dy));
    expect(theme.center.dy, lessThan(logout.center.dy));
    final barRect = tester.getRect(find.byType(SettingsTaskBar));
    expect(language.center.dx, closeTo(barRect.center.dx, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('language, theme and sign-out keep their semantics and actions', (
    tester,
  ) async {
    final notifier = await newNotifier();
    var signedOut = false;
    await pumpBar(
      tester,
      SettingsTaskBar(
        themeNotifier: notifier,
        onSignOut: (_) => signedOut = true,
        extended: true,
      ),
    );

    expect(find.text('EN'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    var language = tester.getSemantics(find.byTooltip('Switch language'));
    while (language.tooltip.isEmpty &&
        language.label.isEmpty &&
        language.parent != null) {
      language = language.parent!;
    }
    final name = language.tooltip.isEmpty ? language.label : language.tooltip;
    final childLabels = <String>[];
    language.visitChildren((child) {
      childLabels.add(child.label);
      return true;
    });
    // Exact name without the visible code (#845).
    expect(name, 'Switch language');
    expect(childLabels.join(' '), isNot(contains('EN')));
    semantics.dispose();

    await tester.tap(find.byTooltip('Switch language'));
    await tester.pumpAndSettle();
    expect(find.text('NO'), findsOneWidget);

    // Theme cycles system -> dark.
    expect(notifier.themeMode, ThemeMode.system);
    await tester.tap(find.byIcon(Icons.brightness_auto));
    await tester.pumpAndSettle();
    expect(notifier.themeMode, ThemeMode.dark);
    expect(find.byIcon(Icons.dark_mode), findsOneWidget);

    await tester.tap(find.byIcon(Icons.logout));
    await tester.pumpAndSettle();
    expect(signedOut, isTrue);
  });

  testWidgets('the bar fits the navigation rail in both modes and the rail '
      'keeps a square top-right corner', (tester) async {
    for (final extended in [false, true]) {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final notifier = await newNotifier();

      await pumpBar(
        tester,
        AppNavigationRail(
          extended: extended,
          selectedIndex: 0,
          onDestinationSelected: (_) {},
          items: const [
            AppNavigationRailItem(
              icon: Icons.home_outlined,
              selectedIcon: Icons.home,
              label: 'Dashboard',
            ),
          ],
          footerItems: const [
            AppNavigationRailItem(
              icon: Icons.settings_outlined,
              selectedIcon: Icons.settings,
              label: 'Settings',
            ),
          ],
          bottom: SettingsTaskBar(
            themeNotifier: notifier,
            onSignOut: (_) {},
            extended: extended,
          ),
        ),
      );

      expect(find.byType(SettingsTaskBar), findsOneWidget);
      expect(tester.takeException(), isNull);

      final language = controlRect(tester, find.byTooltip('Switch language'));
      final logout = controlRect(tester, find.byTooltip('Sign Out'));
      if (extended) {
        expect(
          find.descendant(
            of: find.byType(SettingsTaskBar),
            matching: find.byType(Row),
          ),
          findsOneWidget,
        );
        expect(language.center.dy, logout.center.dy);
      } else {
        expect(language.center.dx, closeTo(logout.center.dx, 0.5));
        expect(language.center.dy, lessThan(logout.center.dy));
      }

      final material = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(AppNavigationRail),
              matching: find.byType(Material),
            )
            .first,
      );
      final shape = material.shape;
      expect(shape, isA<RoundedRectangleBorder>());
      expect(
        ((shape as RoundedRectangleBorder).borderRadius as BorderRadius)
            .topRight,
        Radius.zero,
      );
    }
  });
}
