import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/ui/adaptive_layout.dart';
import 'package:foodsavr/ui/app_theme.dart';
import 'package:foodsavr/utils/app_locales.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:widgetbook/widgetbook.dart';

import '../../tool/widgetbook/addons/adaptive_viewport_addon.dart';
import '../../tool/widgetbook/addons/app_mode_knob.dart';
import '../../tool/widgetbook/addons/feature_module_knob.dart';
import '../../tool/widgetbook/catalog.dart';
import '../../tool/widgetbook/fixtures/widgetbook_di.dart';
import '../../tool/widgetbook/frames/design_comparison_frame.dart';
import '../helpers/test_translation_loader.dart';

class _RegisteredUseCase {
  const _RegisteredUseCase({required this.path, required this.useCase});

  final String path;
  final WidgetbookUseCase useCase;
}

List<_RegisteredUseCase> _collectUseCases(
  List<WidgetbookNode> nodes, [
  String prefix = '',
]) {
  final collected = <_RegisteredUseCase>[];
  for (final node in nodes) {
    final path = prefix.isEmpty ? node.name : '$prefix / ${node.name}';
    if (node is WidgetbookUseCase) {
      collected.add(_RegisteredUseCase(path: path, useCase: node));
    } else if (node.children != null) {
      collected.addAll(_collectUseCases(node.children!, path));
    }
  }
  return collected;
}

void main() {
  final loaders = <String, TestTranslationLoader>{};

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    PackageInfo.setMockInitialValues(
      appName: 'FoodSavr',
      packageName: 'app.foodsavr',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    EasyLocalization.logger.enableLevels = [];
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    await Future.wait([
      initializeDateFormatting('en'),
      initializeDateFormatting('nb'),
    ]);
    for (final language in ['en', 'nb']) {
      loaders[language] = TestTranslationLoader(language);
    }
    ensureWidgetbookDependencies();
    await applyWidgetbookScenario(emptyAccount: false);
  });

  test('catalog exposes all 5 baseline WIDGETS categories', () {
    final categories = buildWidgetbookDirectories()
        .whereType<WidgetbookCategory>()
        .map((c) => c.name)
        .toList();
    expect(
      categories,
      equals(['Shell', 'Dashboard', 'Lists', 'Products', 'Settings']),
    );
    final useCases = _collectUseCases(buildWidgetbookDirectories());
    expect(useCases, isNotEmpty);
  });

  testWidgets(
    'every Widgetbook use case renders cleanly across viewports, locales, and themes',
    (tester) async {
      final useCases = _collectUseCases(buildWidgetbookDirectories());
      final failures = <String>[];

      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final originalOnError = FlutterError.onError;
      final capturedErrors = <FlutterErrorDetails>[];
      FlutterError.onError = capturedErrors.add;

      try {
        for (final entry in useCases) {
          for (final viewport in AdaptiveViewports.smokeTest) {
            tester.view.devicePixelRatio = 1.0;
            tester.view.physicalSize = Size(viewport.width, viewport.height);
            final windowSize = AdaptiveViewports.windowSizeFor(viewport);

            for (final locale in supportedAppLocales) {
              final lang = locale.languageCode;
              for (final brightness in Brightness.values) {
                capturedErrors.clear();
                final scenarioKey =
                    '${entry.path} | ${viewport.name} | $lang | ${brightness.name}';

                await tester.pumpWidget(
                  EasyLocalization(
                    key: ValueKey('el-$scenarioKey'),
                    supportedLocales: supportedAppLocales,
                    startLocale: locale,
                    fallbackLocale: enLocale,
                    saveLocale: false,
                    path: 'assets/translations',
                    assetLoader: loaders[lang]!,
                    child: Builder(
                      builder: (context) {
                        final theme = AppTheme.themeFor(brightness, windowSize);
                        return MaterialApp(
                          debugShowCheckedModeBanner: false,
                          localizationsDelegates: context.localizationDelegates,
                          supportedLocales: context.supportedLocales,
                          locale: context.locale,
                          theme: theme,
                          home: MediaQuery(
                            data: MediaQueryData(
                              size: Size(viewport.width, viewport.height),
                              devicePixelRatio: 1.0,
                            ),
                            child: AppModeScope(
                              mode: WidgetbookAppMode.dashboard,
                              child: WidgetbookFeaturePresetScope(
                                preset: Adr0008Preset.full,
                                child: FeatureModuleScope(
                                  modules: buildWidgetbookFeatureModules(),
                                  child: DesignComparisonModeScope(
                                    mode: ComparisonViewMode.liveOnly,
                                    child: Builder(
                                      key: ValueKey('uc-$scenarioKey'),
                                      builder: entry.useCase.builder,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                );
                await tester.pumpAndSettle();

                final uncaught = tester.takeException();
                if (uncaught != null) {
                  failures.add('$scenarioKey -> Uncaught exception: $uncaught');
                }
                for (final error in capturedErrors) {
                  failures.add(
                    '$scenarioKey -> FlutterError: ${error.exceptionAsString()}',
                  );
                }
              }
            }
          }
        }
      } finally {
        FlutterError.onError = originalOnError;
      }

      expect(failures, isEmpty, reason: failures.join('\n'));
    },
  );

  testWidgets(
    'DesignComparisonFrame side-by-side and Widgetbook root render without errors',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final originalOnError = FlutterError.onError;
      final capturedErrors = <FlutterErrorDetails>[];
      FlutterError.onError = capturedErrors.add;

      try {
        final directories = buildWidgetbookDirectories();
        final useCases = _collectUseCases(directories);
        final dashboardCase = useCases.firstWhere(
          (e) => e.path.contains('DashboardView'),
        );

        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: supportedAppLocales,
            startLocale: enLocale,
            fallbackLocale: enLocale,
            saveLocale: false,
            path: 'assets/translations',
            assetLoader: loaders['en']!,
            child: Builder(
              builder: (context) => MaterialApp(
                debugShowCheckedModeBanner: false,
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                theme: AppTheme.themeFor(Brightness.light, WindowSize.expanded),
                home: MediaQuery(
                  data: const MediaQueryData(size: Size(1280, 800)),
                  child: AppModeScope(
                    mode: WidgetbookAppMode.dashboard,
                    child: WidgetbookFeaturePresetScope(
                      preset: Adr0008Preset.full,
                      child: FeatureModuleScope(
                        modules: buildWidgetbookFeatureModules(),
                        child: DesignComparisonModeScope(
                          mode: ComparisonViewMode.sideBySide,
                          child: Builder(
                            builder: dashboardCase.useCase.builder,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(capturedErrors, isEmpty);
        expect(find.textContaining('WIDGET'), findsOneWidget);
        expect(find.textContaining('PAGE'), findsOneWidget);
      } finally {
        FlutterError.onError = originalOnError;
      }
    },
  );
}
