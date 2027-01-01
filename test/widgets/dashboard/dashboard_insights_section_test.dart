import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/dashboard_insights.dart';
import 'package:foodsavr/models/waste_insight.dart';
import 'package:foodsavr/widgets/insights/waste_insight_card.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';

import '../../helpers/feature_modules.dart';
import '../../helpers/in_memory_preferences_repository.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_insights_section.dart';
import 'package:foodsavr/widgets/dashboard/insight_tile.dart';
import 'package:go_router/go_router.dart';

import '../../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);

  const filled = DashboardInsights(
    productCount: 12,
    expiringSoonCount: 3,
    expiredCount: 2,
    hasExpiries: true,
    shoppingListCount: 1,
    shoppingListItemCount: 7,
    receiptCount: 4,
    recentReceiptItemCount: 9,
  );

  void mockCameras(WidgetTester tester, List<Object> cameras) {
    const channel = MethodChannel('plugins.flutter.io/camera');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => cameras,
    );
    BarcodeScannerService.refreshCameraDetection();
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      BarcodeScannerService.refreshCameraDetection();
    });
  }

  Future<GoRouter> pump(
    WidgetTester tester,
    DashboardInsights insights, {
    double width = 400,
    String language = 'en',
    FeatureModuleRegistry? modules,
    AppModeService? appModes,
    WasteInsight? waste,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) {
            final page = Scaffold(
              body: SingleChildScrollView(
                child: DashboardInsightsSection(
                  actions: _Actions(),
                  camera: CameraCapability(
                    CameraPreferenceService(),
                    CameraPermissionService(CameraPreferenceService()),
                  ),
                  insights: insights,
                  waste: waste,
                  onChanged: () async {},
                ),
              ),
            );
            return modules == null
                ? page
                : FeatureModuleScope(
                    modules: modules,
                    appModes: appModes,
                    child: page,
                  );
          },
        ),
        GoRoute(
          path: '/dashboard/my-products',
          builder: (_, _) => const Text('products'),
        ),
        GoRoute(
          path: '/dashboard/receipts',
          builder: (_, _) => const Text('receipts'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await pumpLocalized(tester, null, routerConfig: router, language: language);
    return router;
  }

  String path(GoRouter router) =>
      router.routeInformationProvider.value.uri.toString();

  testWidgets('shows a figure per statistic when data exists', (tester) async {
    await pump(tester, filled);

    expect(tester.takeException(), isNull);
    expect(find.byType(InsightTile), findsNWidgets(5));
    for (final text in [
      '12',
      '3',
      '2',
      '7',
      '4',
      '9 items in the last 30 days',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.text('Add Product'), findsNothing);
    expect(find.text('Date stock'), findsNothing);
    expect(find.text('Scan Receipt'), findsNothing);
    expect(find.text('New Shopping List'), findsNothing);
  });

  testWidgets('renders no zero-valued tile or detail', (tester) async {
    await pump(
      tester,
      const DashboardInsights(
        productCount: 12,
        hasExpiries: true,
        shoppingListCount: 1,
        receiptCount: 4,
      ),
    );

    expect(find.byType(InsightTile), findsNWidgets(2));
    expect(find.text('0'), findsNothing);
    expect(find.textContaining('last 30 days'), findsNothing);
  });

  testWidgets('the tiles link to their filtered lists', (tester) async {
    final router = await pump(tester, filled);

    await tester.tap(find.text('Expiring Soon'));
    await tester.pumpAndSettle();
    expect(path(router), '/dashboard/my-products?status=expiring&sort=expiry');

    router.go('/');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Expired'));
    await tester.pumpAndSettle();
    expect(path(router), '/dashboard/my-products?status=expired&sort=expiry');

    router.go('/');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Receipts registered'));
    await tester.pumpAndSettle();
    expect(path(router), '/dashboard/receipts');
  });

  testWidgets('without data every tile offers its enriching action', (
    tester,
  ) async {
    mockCameras(tester, const [
      {'name': 'back', 'lensFacing': 'back', 'sensorOrientation': 90},
    ]);
    await pump(tester, const DashboardInsights());

    expect(tester.takeException(), isNull);
    // One tile covers both expiry statistics.
    expect(find.byType(InsightTile), findsNWidgets(4));
    expect(find.text('Expired'), findsNothing);
    for (final text in [
      'Add Product',
      'Date stock',
      'New Shopping List',
      'Scan Receipt',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
  });

  for (final (key, hidden) in [
    ('module_expiry_tracking', 'Date stock'),
    ('module_receipt_scan', 'Scan Receipt'),
    ('module_shopping_lists', 'New Shopping List'),
  ]) {
    testWidgets('switching off $key hides only $hidden', (tester) async {
      mockCameras(tester, const [
        {'name': 'back', 'lensFacing': 'back', 'sensorOrientation': 90},
      ]);
      final catalog = File(featureModuleCatalogAsset).readAsStringSync();
      await pump(
        tester,
        const DashboardInsights(),
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (candidate) => candidate != key,
        ),
      );

      expect(find.byType(InsightTile), findsNWidgets(3));
      for (final text in [
        'Add Product',
        'Date stock',
        'New Shopping List',
        'Scan Receipt',
      ]) {
        expect(find.text(text), text == hidden ? findsNothing : findsOneWidget);
      }
    });
  }

  testWidgets('switching off basic insights hides expiry figures and waste', (
    tester,
  ) async {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pump(
      tester,
      filled,
      waste: const WasteInsight(current: UsageTotals(used: 6, discarded: 2)),
      modules: FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (candidate) => candidate != 'module_basic_insights',
      ),
    );

    expect(find.text('Expiring Soon'), findsNothing);
    expect(find.text('Expired'), findsNothing);
    expect(find.byType(WasteInsightCard), findsNothing);
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('switching off expiry tracking hides expiry figures', (
    tester,
  ) async {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pump(
      tester,
      filled,
      modules: FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (candidate) => candidate != 'module_expiry_tracking',
      ),
    );

    expect(find.text('Expiring Soon'), findsNothing);
    expect(find.text('Expired'), findsNothing);
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('switching off shopping lists hides the shopping figure', (
    tester,
  ) async {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pump(
      tester,
      filled,
      modules: FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (candidate) => candidate != 'module_shopping_lists',
      ),
    );

    expect(find.text('7'), findsNothing);
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('switching off receipt scanning hides the receipts figure', (
    tester,
  ) async {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pump(
      tester,
      filled,
      modules: FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (candidate) => candidate != 'module_receipt_scan',
      ),
    );

    expect(find.text('Receipts registered'), findsNothing);
    expect(find.text('4'), findsNothing);
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('the empty receipt tile is hidden without a camera', (
    tester,
  ) async {
    mockCameras(tester, const []);
    await pump(tester, const DashboardInsights());

    // The tile would only offer an impossible scan, so it stays out (#1251).
    expect(find.text('Receipts registered'), findsNothing);
    expect(find.text('No camera available'), findsNothing);
    expect(find.text('Scan Receipt'), findsNothing);
    expect(find.byType(InsightTile), findsNWidgets(3));
  });

  testWidgets('the empty receipt tile offers a scan with a camera', (
    tester,
  ) async {
    mockCameras(tester, const [
      {'name': 'back', 'lensFacing': 'back', 'sensorOrientation': 90},
    ]);
    await pump(tester, const DashboardInsights());

    expect(find.text('Receipts registered'), findsOneWidget);
    expect(find.text('Scan Receipt'), findsOneWidget);
    expect(find.text('No camera available'), findsNothing);
  });

  testWidgets('desktop platforms hide the empty receipt tile', (tester) async {
    await pump(tester, const DashboardInsights());

    expect(find.text('Receipts registered'), findsNothing);
    expect(find.text('Scan Receipt'), findsNothing);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('expiry mode hides shopping and receipt tiles', (tester) async {
    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    addTearDown(preferences.dispose);
    final modes = AppModeService(
      AppModeCatalog.parse(File(appModeCatalogAsset).readAsStringSync()),
      preferences,
    );
    addTearDown(modes.dispose);
    await modes.applyMode('expiry');
    final modules = bundledResolver(preferences).modules;

    await pump(tester, filled, modules: modules, appModes: modes);

    expect(find.text('7'), findsNothing);
    expect(find.text('4'), findsNothing);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('12'), findsNothing);
    expect(modules.isEnabled(FeatureModuleIds.shoppingLists), isTrue);
  });

  for (final language in ['en', 'nb']) {
    for (final width in [320.0, 700.0, 1400.0]) {
      testWidgets('tiles fit $width px in $language', (tester) async {
        await pump(tester, filled, width: width, language: language);

        expect(tester.takeException(), isNull);
        expect(find.textContaining('dashboard.'), findsNothing);
        for (final tile in find.byType(InsightTile).evaluate()) {
          final rect = tester.getRect(find.byWidget(tile.widget));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(width));
        }
      });
    }
  }
}

class _Actions implements DashboardActions {
  @override
  Future<bool> run(BuildContext context, DashboardAction action) async => false;
}
