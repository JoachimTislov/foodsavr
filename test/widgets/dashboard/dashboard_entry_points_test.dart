import 'dart:async';
import 'dart:io';

import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/app_mode_service.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/dashboard_entry_action.dart';
import 'package:foodsavr/models/dashboard_insights.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/views/batch_expiry_view.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/data_export_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/views/receipt_scan_view.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_action_button.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_entry_points.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/widgets/settings/data_export_section.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/in_memory_preferences_repository.dart';
import '../../support/localized_app.dart';

import 'package:foodsavr/utils/collection_create_flow.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';

import '../../support/app_flows.dart';

class _Auth extends Mock implements IAuthService {}

class _Products extends Mock implements ProductService {}

class _Collections extends Mock implements CollectionService {}

class _OAuth extends Mock implements IOAuthService {}

void main() {
  setUpAll(() async {
    registerFallbackValue(CollectionType.inventory);
    registerFallbackValue(Provider.coop);
    await setUpLocalizedApp();
  });

  late _OAuth oauth;
  late _Collections collections;
  var changes = 0;

  setUp(() async {
    await getIt.reset();
    changes = 0;
    final auth = _Auth();
    when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
    when(() => auth.getUserId()).thenReturn('user');
    collections = _Collections();
    when(
      () => collections.getCollectionsForUser('user', type: any(named: 'type')),
    ).thenAnswer((_) async => <Collection>[]);
    oauth = _OAuth();
    when(() => oauth.getConnection(any())).thenAnswer((_) async => null);
    getIt
      ..registerSingleton<Logger>(Logger(level: Level.off))
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<ProductService>(_Products())
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<PreferencesController>(
        PreferencesController(
          auth,
          InMemoryPreferencesRepository(),
          Logger(level: Level.off),
        ),
      )
      ..registerSingleton<IntakeReceiptLineTracker>(
        SessionReceiptLineTracker(),
      );
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  /// Reports [cameras] as the device's cameras.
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

  const backCamera = {
    'name': 'back',
    'lensFacing': 'back',
    'sensorOrientation': 90,
  };

  AppModeCatalog bundledModes() =>
      AppModeCatalog.parse(File(appModeCatalogAsset).readAsStringSync());

  Future<GoRouter> pump(
    WidgetTester tester, {
    double width = 1280,
    String language = 'en',
    Set<DashboardAction> hidden = const {},
    bool canTransfer = false,
    FeatureModuleRegistry? modules,
    AppModeService? appModes,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font (Ahem) is far wider than the real one.
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: SingleChildScrollView(
              child: DashboardEntryPoints(
                actions: getIt<DashboardActions>(),
                createFlow: getIt<CollectionCreateFlow>(),
                camera: getIt<CameraCapability>(),
                newIntegrations: () => getIt.isRegistered<OAuthController>()
                    ? getIt<OAuthController>()
                    : null,
                logger: getIt<Logger>(),
                exportService: getIt<DataExportService>(),
                authService: getIt<IAuthService>(),
                onChanged: () async => changes++,
                hidden: hidden,
                canTransfer: canTransfer,
              ),
            ),
          ),
        ),
        GoRoute(path: '/settings', builder: (_, _) => const Text('settings')),
        GoRoute(
          path: '/settings/functionality',
          builder: (_, _) => const Text('functionality'),
        ),
        GoRoute(path: '/import', builder: (_, _) => const Text('import-view')),
        GoRoute(
          path: '/dashboard/activity',
          builder: (_, _) => const Text('activity'),
        ),
        GoRoute(
          path: '/dashboard/registry',
          builder: (_, _) => const Text('registry'),
        ),
        GoRoute(
          path: '/dashboard/transfer',
          builder: (_, _) => const Text('transfer'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await pumpLocalized(tester, null, routerConfig: router, language: language);
    if (modules != null) {
      // Above the router, as the shell route places it above the dashboard.
      final app = tester.widget(find.byType(EasyLocalization));
      await tester.pumpWidget(
        FeatureModuleScope(modules: modules, appModes: appModes, child: app),
      );
      await tester.pumpAndSettle();
    }
    return router;
  }

  DashboardActionButton button(WidgetTester tester, String label) =>
      tester.widget(find.widgetWithText(DashboardActionButton, label));

  testWidgets('without a camera Scan Receipt is disabled and explained', (
    tester,
  ) async {
    mockCameras(tester, const []);
    await pump(tester);

    expect(button(tester, 'Scan Receipt').onTap, isNull);
    expect(find.text('No camera available'), findsOneWidget);
    expect(
      find.byTooltip(
        'Receipt scanning needs a connected camera that is allowed in '
        'Settings.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Scan Receipt'));
    await tester.pumpAndSettle();
    expect(find.byType(ReceiptScanView), findsNothing);
  });

  testWidgets('desktop platforms never enable Scan Receipt', (tester) async {
    mockCameras(tester, const [backCamera]);
    await pump(tester);

    expect(button(tester, 'Scan Receipt').onTap, isNull);
    expect(find.text('No camera available'), findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('with a camera Scan Receipt opens the scanner', (tester) async {
    mockCameras(tester, const [backCamera]);
    await pump(tester);

    expect(button(tester, 'Scan Receipt').onTap, isNotNull);
    expect(button(tester, 'Scan Receipt').primary, isTrue);
    expect(button(tester, 'Add Product').primary, isFalse);
    expect(button(tester, 'Date stock').primary, isFalse);
    expect(find.text('Register what you already have'), findsNothing);
    expect(find.text('No camera available'), findsNothing);

    await tester.tap(find.text('Scan Receipt'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(ReceiptScanView), findsOneWidget);
  });

  testWidgets('Import opens the Intake Import view', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();

    expect(find.text('import-view'), findsOneWidget);
    expect(changes, 0);
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('Export opens a closable modal at $width px', (tester) async {
      await pump(tester, width: width);

      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(DataExportSection), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(DataExportSection), findsNothing);
    });
  }

  for (final (label, type) in [
    ('New Shopping List', CollectionType.shoppingList),
    ('New Inventory', CollectionType.inventory),
  ]) {
    testWidgets('$label creates a collection of its type', (tester) async {
      when(
        () => collections.createWithDefaultName(
          any(),
          any(),
          baseName: any(named: 'baseName'),
        ),
      ).thenThrow(StateError('offline'));
      await pump(tester);

      await tester.tap(find.text(label));
      await tester.pumpAndSettle();

      verify(
        () => collections.createWithDefaultName(
          'user',
          type,
          baseName: any(named: 'baseName'),
        ),
      ).called(1);
      expect(find.byType(Dialog), findsNothing);
    });
  }

  testWidgets('both create buttons are disabled while a create runs', (
    tester,
  ) async {
    final pending = Completer<Collection>();
    when(
      () => collections.createWithDefaultName(
        any(),
        any(),
        baseName: any(named: 'baseName'),
      ),
    ).thenAnswer((_) => pending.future);
    await pump(tester);

    await tester.tap(find.text('New Inventory'));
    await tester.pump();

    expect(button(tester, 'New Inventory').onTap, isNull);
    expect(button(tester, 'New Shopping List').onTap, isNull);

    pending.completeError(StateError('offline'));
    await tester.pumpAndSettle();

    expect(button(tester, 'New Inventory').onTap, isNotNull);
    expect(button(tester, 'New Shopping List').onTap, isNotNull);
  });

  testWidgets('Date stock opens the batch expiry session', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Date stock'));
    await tester.pumpAndSettle();

    expect(find.byType(BatchExpiryView), findsOneWidget);
  });

  testWidgets('a default action stays visible and Import stays', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('Add Product'), findsOneWidget);
    expect(find.text('Import'), findsOneWidget);
    expect(find.text('Export'), findsOneWidget);
  });

  testWidgets('a user-hidden action stays hidden', (tester) async {
    await getIt<PreferencesController>().setDashboardActionShown(
      DashboardEntryAction.addProduct,
      false,
    );
    await pump(tester);

    expect(find.text('Add Product'), findsNothing);
    expect(find.text('Import'), findsOneWidget);
    expect(find.text('Date stock'), findsOneWidget);
  });

  testWidgets('an insight action stays hidden even when the user left it on', (
    tester,
  ) async {
    await pump(tester, hidden: {DashboardAction.addProduct});

    expect(find.text('Add Product'), findsNothing);
    expect(find.text('Date stock'), findsOneWidget);
    expect(find.text('Import'), findsOneWidget);
  });

  testWidgets('actions offered by an insight tile are not repeated', (
    tester,
  ) async {
    await pump(tester, hidden: DashboardAction.values.toSet());

    for (final label in [
      'Add Product',
      'Date stock',
      'Scan Receipt',
      'New Shopping List',
    ]) {
      expect(find.text(label), findsNothing);
    }
    for (final label in ['Import', 'Export', 'New Inventory']) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('the registry opens from the quick actions', (tester) async {
    final router = await pump(tester);

    await tester.tap(find.text('Product registry'));
    await tester.pumpAndSettle();

    expect(
      router.routeInformationProvider.value.uri.path,
      '/dashboard/registry',
    );
  });

  testWidgets('the activity feed opens from the quick actions', (tester) async {
    final router = await pump(tester);

    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();

    expect(
      router.routeInformationProvider.value.uri.path,
      '/dashboard/activity',
    );
  });

  testWidgets('Transfer is offered only with several inventories', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Transfer'), findsNothing);

    await pump(tester, canTransfer: true);
    expect(find.text('Transfer'), findsOneWidget);
  });

  testWidgets('Add Product opens a modal where no camera can scan', (
    tester,
  ) async {
    mockCameras(tester, const []);
    final router = await pump(tester);

    await tester.tap(find.text('Add Product'));
    await tester.pumpAndSettle();

    expect(find.text('Barcode or product name'), findsOneWidget);
    expect(router.routeInformationProvider.value.uri.path, '/');
  });

  testWidgets('integrations are hidden without a controller', (tester) async {
    await pump(tester);

    expect(find.text('Integrations'), findsNothing);
  });

  testWidgets('integrations are hidden when none is configured', (
    tester,
  ) async {
    getIt.registerSingleton(OAuthController(oauth, Logger(level: Level.off)));
    await pump(tester);

    expect(find.text('Integrations'), findsNothing);
  });

  testWidgets('integrations are hidden when they cannot be loaded', (
    tester,
  ) async {
    when(() => oauth.getConnection(any())).thenThrow(StateError('storage'));
    getIt.registerSingleton(OAuthController(oauth, Logger(level: Level.off)));
    await pump(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Integrations'), findsNothing);
  });

  testWidgets('a configured integration opens Settings', (tester) async {
    when(() => oauth.getConnection(any())).thenAnswer(
      (invocation) async =>
          invocation.positionalArguments.single == Provider.coop
          ? const Connection(sourceId: 'coop')
          : null,
    );
    getIt.registerSingleton(OAuthController(oauth, Logger(level: Level.off)));
    final router = await pump(tester);

    expect(button(tester, 'Integrations').primary, isTrue);
    await tester.tap(find.text('Integrations'));
    await tester.pumpAndSettle();

    expect(
      router.routeInformationProvider.value.uri.path,
      '/settings/functionality',
    );
  });

  /// The bundled catalog with [disabled] switched off remotely.
  FeatureModuleRegistry without(String disabled) {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    final key = FeatureModuleRegistry.parse(
      catalog,
    ).module(disabled).remoteConfigKey;
    return FeatureModuleRegistry.parse(
      catalog,
      remoteEnabled: (candidate) => candidate != key,
    );
  }

  for (final (module, hiddenLabel) in [
    (FeatureModuleIds.receiptScan, 'Scan Receipt'),
    (FeatureModuleIds.expiryTracking, 'Date stock'),
    (FeatureModuleIds.sharedCatalog, 'Product registry'),
    (FeatureModuleIds.shoppingLists, 'New Shopping List'),
    (FeatureModuleIds.activity, 'Activity'),
  ]) {
    testWidgets('disabling $module hides only $hiddenLabel', (tester) async {
      await pump(tester, modules: without(module));

      expect(find.text(hiddenLabel), findsNothing);
      expect(find.text('Import'), findsOneWidget);
      if (module == FeatureModuleIds.shoppingLists) {
        expect(find.byType(DashboardActionButton), findsNWidgets(8));
      } else {
        expect(find.byType(DashboardActionButton), findsNWidgets(8));
      }
    });
  }

  testWidgets(
    'disabling transfers hides Transfer even when canTransfer is true',
    (tester) async {
      await pump(
        tester,
        canTransfer: true,
        modules: without(FeatureModuleIds.transfers),
      );

      expect(find.text('Transfer'), findsNothing);
      expect(find.byType(DashboardActionButton), findsNWidgets(9));
    },
  );

  testWidgets('integrations stay hidden when storePurchaseSync is disabled', (
    tester,
  ) async {
    when(() => oauth.getConnection(any())).thenAnswer(
      (invocation) async =>
          invocation.positionalArguments.single == Provider.coop
          ? const Connection(sourceId: 'coop')
          : null,
    );
    getIt.registerSingleton(OAuthController(oauth, Logger(level: Level.off)));
    await pump(
      tester,
      modules: FeatureModuleRegistry.parse(
        File(featureModuleCatalogAsset).readAsStringSync(),
      ),
    );

    expect(find.text('Integrations'), findsNothing);
  });

  testWidgets('a module depending on a disabled one is hidden with it', (
    tester,
  ) async {
    FeatureModule module(String id, List<String> dependencies) => FeatureModule(
      id: id,
      dependencies: dependencies,
      costClass: 'onDevice',
      entitlement: 'standard',
      userHideable: true,
      trialable: false,
      killSwitchable: true,
      remoteConfigKey: 'module_$id',
      status: 'built',
    );
    await pump(
      tester,
      modules: FeatureModuleRegistry([
        module(FeatureModuleIds.inventory, const []),
        module(FeatureModuleIds.shoppingLists, const [
          FeatureModuleIds.inventory,
        ]),
        module(FeatureModuleIds.activity, const []),
        module(FeatureModuleIds.expiryTracking, const []),
        module(FeatureModuleIds.sharedCatalog, const []),
        module(FeatureModuleIds.transfers, const [FeatureModuleIds.inventory]),
        module(FeatureModuleIds.storePurchaseSync, const [
          FeatureModuleIds.inventory,
        ]),
        module(FeatureModuleIds.receiptScan, const [
          FeatureModuleIds.expiryTracking,
        ]),
      ], remoteEnabled: (key) => key != 'module_expiryTracking'),
    );

    expect(find.text('Date stock'), findsNothing);
    expect(find.text('Scan Receipt'), findsNothing);
    expect(find.text('Add Product'), findsOneWidget);
    expect(find.byType(DashboardActionButton), findsNWidgets(7));
  });

  testWidgets('expiry mode hides list actions while the API stays enabled', (
    tester,
  ) async {
    mockCameras(tester, const [backCamera]);
    final preferences = getIt<PreferencesController>();
    final modes = AppModeService(bundledModes(), preferences);
    addTearDown(modes.dispose);
    await modes.applyMode('expiry');
    final modules = FeatureModuleRegistry.parse(
      File(featureModuleCatalogAsset).readAsStringSync(),
    );

    await pump(tester, modules: modules, appModes: modes);

    expect(find.text('Create Shopping List'), findsNothing);
    expect(find.text('Scan Receipt'), findsNothing);
    expect(modules.isEnabled(FeatureModuleIds.shoppingLists), isTrue);
    expect(modules.isEnabled(FeatureModuleIds.receiptScan), isTrue);
  });

  for (final language in ['en', 'nb']) {
    for (final width in [320.0, 700.0, 1400.0]) {
      testWidgets('quick actions fit $width px in $language', (tester) async {
        await pump(tester, width: width, language: language);

        expect(tester.takeException(), isNull);
        expect(find.byType(DashboardActionButton), findsNWidgets(9));
        expect(find.textContaining('dashboard.'), findsNothing);
      });
    }
  }
}
