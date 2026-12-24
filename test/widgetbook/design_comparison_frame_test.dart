import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/ui/adaptive_layout.dart';
import 'package:foodsavr/ui/app_theme.dart';

import '../../tool/widgetbook/addons/feature_module_knob.dart';
import '../../tool/widgetbook/fixtures/kitchen_fixtures.dart';
import '../../tool/widgetbook/fixtures/widgetbook_di.dart';
import '../../tool/widgetbook/frames/design_comparison_frame.dart';
import '../../tool/widgetbook/frames/render_image.dart';
import '../../tool/widgetbook/stories/dashboard_stories.dart';

class _TestAssetBundle extends CachingAssetBundle {
  _TestAssetBundle(this.assets);

  final Set<String> assets;

  @override
  Future<ByteData> load(String key) async {
    if (key == 'AssetManifest.bin') {
      final manifest = <String, List<Map<String, Object>>>{
        for (final asset in assets) asset: const <Map<String, Object>>[],
      };
      final encoded = const StandardMessageCodec().encodeMessage(manifest);
      if (encoded != null) return encoded;
    }
    if (key == 'AssetManifest.json') {
      final jsonMap = <String, List<String>>{
        for (final asset in assets) asset: <String>[asset],
      };
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(jsonMap)));
      return ByteData.sublistView(bytes);
    }
    throw FlutterError('Missing test asset: $key');
  }
}

void main() {
  tearDown(() {
    setBundledRenderAssetsForTest(null);
  });

  group('DesignComparisonFrame.candidateRenderPaths', () {
    test(
      'orders expanded dark candidates from most specific to screen.png',
      () {
        expect(
          DesignComparisonFrame.candidateRenderPaths(
            targetSubdir: 'dashboard/full',
            windowSize: WindowSize.expanded,
            brightness: Brightness.dark,
          ),
          equals([
            'dashboard/full/screen_expanded_dark.png',
            'dashboard/full/screen_expanded.png',
            'dashboard/full/screen_medium_dark.png',
            'dashboard/full/screen_medium.png',
            'dashboard/full/screen.png',
          ]),
        );
      },
    );

    test('orders medium and compact light/dark candidates cleanly', () {
      expect(
        DesignComparisonFrame.candidateRenderPaths(
          targetSubdir: 'modes/inventory',
          windowSize: WindowSize.medium,
          brightness: Brightness.light,
        ),
        equals([
          'modes/inventory/screen_medium.png',
          'modes/inventory/screen.png',
        ]),
      );
      expect(
        DesignComparisonFrame.candidateRenderPaths(
          targetSubdir: 'modes/inventory',
          windowSize: WindowSize.compact,
          brightness: Brightness.dark,
        ),
        equals([
          'modes/inventory/screen_dark.png',
          'modes/inventory/screen.png',
        ]),
      );
    });
  });

  group('Bundled render fallback resolution (Web AssetManifest path)', () {
    test(
      'skips missing specific variants without throwing and picks best match',
      () async {
        final bundle = _TestAssetBundle({
          'design/renders/pages/dashboard/full/screen.png',
          'design/renders/pages/dashboard/full/screen_medium.png',
        });
        await preloadRenderAssetManifest(bundle: bundle);

        final resolved = firstBundledRenderCandidate(
          DesignComparisonFrame.candidateRenderPaths(
            targetSubdir: 'dashboard/full',
            windowSize: WindowSize.expanded,
            brightness: Brightness.dark,
          ),
        );
        expect(resolved, equals('dashboard/full/screen_medium.png'));
      },
    );

    testWidgets(
      'TargetRenderImageView resolves bundled candidate via syncResolver and notifies resolved path',
      (tester) async {
        setBundledRenderAssetsForTest({
          'design/renders/pages/custom/story/screen.png',
        });
        String? resolvedPath;
        TargetRenderSource? builtSource;

        await tester.pumpWidget(
          MaterialApp(
            home: TargetRenderImageView(
              candidateRelativePaths: const [
                'custom/story/screen_expanded_dark.png',
                'custom/story/screen.png',
              ],
              syncResolver: (candidates, failed) {
                final filtered = [
                  for (final c in candidates)
                    if (!failed.contains(c)) c,
                ];
                final match = firstBundledRenderCandidate(filtered);
                return match == null
                    ? null
                    : TargetRenderSource(
                        relativePath: match,
                        isLocalFile: false,
                      );
              },
              imageBuilder: (source, fit, alignment, errorBuilder) {
                builtSource = source;
                return Text('IMAGE:${source.relativePath}');
              },
              fallbackBuilder: (activePath) => Text('MISSING:$activePath'),
              onResolvedPath: (path) => resolvedPath = path,
            ),
          ),
        );
        await tester.pump();

        expect(builtSource?.relativePath, equals('custom/story/screen.png'));
        expect(resolvedPath, equals('custom/story/screen.png'));
        expect(find.text('IMAGE:custom/story/screen.png'), findsOneWidget);
      },
    );

    testWidgets(
      'DesignComparisonFrame renders graceful placeholder when no render file exists',
      (tester) async {
        setBundledRenderAssetsForTest(const <String>{});
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.themeFor(Brightness.light, WindowSize.expanded),
            home: const MediaQuery(
              data: MediaQueryData(size: Size(1280, 800)),
              child: DesignComparisonFrame(
                widgetPath: 'lib/views/dashboard_view.dart',
                targetSubdir: 'nonexistent/missing-preview',
                modeOverride: ComparisonViewMode.targetOnly,
                child: SizedBox.shrink(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Target render preview unavailable in this bundle'),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'design/renders/pages/nonexistent/missing-preview/',
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('Story render directories & pubspec asset coverage', () {
    test(
      'every story targetSubdir resolves on disk across viewports/themes and is declared in pubspec.yaml',
      () {
        final storiesDir = Directory('tool/widgetbook/stories');
        expect(storiesDir.existsSync(), isTrue);

        final subdirPattern = RegExp(r"targetSubdir:\s*'([^']+)'");
        final subdirs = <String>{};
        for (final entity in storiesDir.listSync().whereType<File>()) {
          if (!entity.path.endsWith('.dart')) continue;
          final content = entity.readAsStringSync();
          for (final match in subdirPattern.allMatches(content)) {
            subdirs.add(match.group(1)!);
          }
        }
        expect(subdirs, isNotEmpty);

        for (final subdir in subdirs) {
          for (final size in WindowSize.values) {
            for (final brightness in Brightness.values) {
              final candidates = DesignComparisonFrame.candidateRenderPaths(
                targetSubdir: subdir,
                windowSize: size,
                brightness: brightness,
              );
              final resolved = resolveTargetRenderSync(
                candidateRelativePaths: candidates,
              );
              expect(
                resolved,
                isNotNull,
                reason:
                    'No PNG found on disk for $subdir (${size.name}, ${brightness.name})',
              );
            }
          }
        }

        final pubspec = File('pubspec.yaml').readAsStringSync();
        final rendersRoot = Directory('design/renders/pages');
        final leafDirs = rendersRoot
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.png'))
            .map((f) => '${f.parent.path.replaceAll('\\', '/')}/')
            .toSet();
        expect(leafDirs, isNotEmpty);
        for (final dir in leafDirs) {
          expect(
            pubspec.contains(dir),
            isTrue,
            reason: 'pubspec.yaml flutter.assets must declare $dir for web',
          );
        }
      },
    );
  });

  group('WidgetbookScenarioHost & FeatureModuleScopeOverrideIfNeeded', () {
    testWidgets(
      'WidgetbookScenarioHost restores populated fixtures when unmounting an empty-account story',
      (tester) async {
        ensureWidgetbookDependencies();
        await applyWidgetbookScenario(emptyAccount: false);

        await tester.pumpWidget(
          const MaterialApp(
            home: WidgetbookScenarioHost(
              emptyAccount: true,
              child: SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final emptyCollections = await getIt<CollectionService>()
            .getCollectionsForUser(KitchenFixtures.userId);
        expect(emptyCollections, isEmpty);

        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pumpAndSettle();

        final restoredCollections = await getIt<CollectionService>()
            .getCollectionsForUser(KitchenFixtures.userId);
        expect(restoredCollections, isNotEmpty);
      },
    );

    testWidgets(
      'FeatureModuleScopeOverrideIfNeeded preserves addon per-module toggles when preset override is null',
      (tester) async {
        final addonModules = buildWidgetbookFeatureModules(
          preset: Adr0008Preset.full,
          overrides: {FeatureModuleIds.expiryTracking: false},
        );
        bool? expiryEnabledWithoutOverride;
        bool? expiryEnabledWithOverride;

        await tester.pumpWidget(
          MaterialApp(
            home: WidgetbookFeaturePresetScope(
              preset: Adr0008Preset.full,
              child: FeatureModuleScope(
                modules: addonModules,
                child: Column(
                  children: [
                    FeatureModuleScopeOverrideIfNeeded(
                      preset: null,
                      child: Builder(
                        builder: (context) {
                          expiryEnabledWithoutOverride =
                              FeatureModuleScope.isEnabled(
                                context,
                                FeatureModuleIds.expiryTracking,
                              );
                          return const SizedBox.shrink();
                        },
                      ),
                    ),
                    FeatureModuleScopeOverrideIfNeeded(
                      preset: Adr0008Preset.full,
                      child: Builder(
                        builder: (context) {
                          expiryEnabledWithOverride =
                              FeatureModuleScope.isEnabled(
                                context,
                                FeatureModuleIds.expiryTracking,
                              );
                          return const SizedBox.shrink();
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(expiryEnabledWithoutOverride, isFalse);
        expect(expiryEnabledWithOverride, isTrue);
      },
    );
  });
}
