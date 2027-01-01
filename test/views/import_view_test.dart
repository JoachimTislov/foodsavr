import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/app/routes.dart' show captureRoutes;
import 'package:foodsavr/controllers/pending_items_controller.dart';
import 'package:foodsavr/controllers/store_purchase_sync_controller.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_receipt_repository.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/receipt_ingestion_service.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/views/import_view.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:foodsavr/widgets/common/adaptive_sheet.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../support/localized_app.dart';

class _OAuth extends Mock implements IOAuthService {}

class _Auth extends Mock implements IAuthService {}

class _Products extends Mock implements ProductService {}

class _Import extends Mock implements ImportService {}

class _Ingestion extends Mock implements ReceiptIngestionService {}

class _Receipts extends Mock implements IReceiptRepository {}

class _Actions extends Mock implements DashboardActions {}

class _QuickImport extends Mock implements QuickImportShopping {}

class _FakePurchaseSource implements SourceAdapter {
  _FakePurchaseSource({required this.connected});

  final bool connected;

  @override
  String get id => 'rema';

  @override
  String get displayName => 'Rema';

  @override
  String get logoPath => 'assets/logos/rema.svg';

  @override
  Set<SourceCapability> get capabilities => const {
    SourceCapability.purchaseHistory,
  };

  @override
  Future<Connection?> connection() async =>
      Connection(sourceId: id, connected: connected);

  @override
  bool get usesWebView => false;

  @override
  Future<void> connect() async {}

  @override
  void cancelConnect() {}

  @override
  Future<void> disconnect({String? account}) async {}

  @override
  Future<TransactionPage> listTransactions({String? since}) async =>
      const TransactionPage([]);
}

void main() {
  late _OAuth oauth;
  late OAuthController oauthController;
  late StorePurchaseSyncController sync;

  setUpAll(() async {
    registerFallbackValue(Provider.coop);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await setUpLocalizedApp();
  });

  var registered = false;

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

  Future<void> registerImport({required bool connected}) async {
    if (registered) {
      sync.dispose();
      oauthController.dispose();
    }
    await getIt.reset();
    registered = true;
    oauth = _OAuth();
    when(() => oauth.getConnection(any())).thenAnswer((_) async => null);
    when(() => oauth.signedInAccount).thenReturn('user');
    when(() => oauth.signedInSession).thenReturn(('user', 1));
    final auth = _Auth();
    when(() => auth.getUserId()).thenReturn('user');
    final products = _Products();
    when(() => products.getProducts(any())).thenAnswer((_) async => []);
    oauthController = OAuthController(
      oauth,
      Logger(level: Level.off),
      sources: SourceAdapterRegistry([
        _FakePurchaseSource(connected: connected),
      ]),
      isWebOverride: false,
    );
    sync = StorePurchaseSyncController(
      auth,
      _Import(),
      products,
      PendingItemsController(
        _Ingestion(),
        products,
        _Receipts(),
        Logger(level: Level.off),
      ),
      oauthController,
      InMemoryLocalKeyValueStore(),
      Logger(level: Level.off),
    );
    final cameraPreference = CameraPreferenceService();
    getIt
      ..registerSingleton<Logger>(Logger(level: Level.off))
      ..registerSingleton<DashboardActions>(_Actions())
      ..registerSingleton<QuickImportShopping>(_QuickImport())
      ..registerSingleton<OAuthController>(oauthController)
      ..registerSingleton<StorePurchaseSyncController>(sync)
      ..registerSingleton<CameraCapability>(
        CameraCapability(
          cameraPreference,
          CameraPermissionService(cameraPreference),
        ),
      );
  }

  setUp(() => registerImport(connected: false));

  tearDown(() async {
    if (registered) {
      sync.dispose();
      oauthController.dispose();
      registered = false;
    }
    await getIt.reset();
  });

  testWidgets('lists every Intake way in, including grocery stores', (
    tester,
  ) async {
    mockCameras(tester, const [backCamera]);
    await pumpLocalized(tester, const ImportView());
    await tester.pumpAndSettle();

    expect(find.text('Import'), findsWidgets);
    expect(find.byKey(const Key('import_receipt_scan')), findsOneWidget);
    expect(find.byKey(const Key('import_barcode_scan')), findsOneWidget);
    expect(find.byKey(const Key('import_paste_list')), findsOneWidget);
    expect(find.byKey(const Key('import_catalog_pick')), findsOneWidget);
    expect(find.byKey(const Key('import_loyalty_cards')), findsOneWidget);
    expect(find.text('GROCERY INTEGRATIONS'), findsOneWidget);
    expect(find.byKey(const Key('import_sync_purchases')), findsNothing);
  });

  testWidgets('without a camera the scan tiles are hidden', (tester) async {
    mockCameras(tester, const []);
    await pumpLocalized(tester, const ImportView());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('import_receipt_scan')), findsNothing);
    expect(find.byKey(const Key('import_barcode_scan')), findsNothing);
    expect(find.byKey(const Key('import_paste_list')), findsOneWidget);
    expect(find.byKey(const Key('import_catalog_pick')), findsOneWidget);
    expect(find.byKey(const Key('import_loyalty_cards')), findsOneWidget);
  });

  testWidgets('desktop platforms hide the scan tiles', (tester) async {
    mockCameras(tester, const [backCamera]);
    await pumpLocalized(tester, const ImportView());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('import_receipt_scan')), findsNothing);
    expect(find.byKey(const Key('import_barcode_scan')), findsNothing);
    expect(find.byKey(const Key('import_paste_list')), findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'offers Sync purchases when a connected store can deliver history',
    (tester) async {
      await registerImport(connected: true);
      await pumpLocalized(tester, const ImportView());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('import_sync_purchases')), findsOneWidget);
      expect(find.text('Sync purchases'), findsOneWidget);
    },
  );

  testWidgets(
    'shows store connections under loyaltyCards while keeping Sync purchases hidden',
    (tester) async {
      await registerImport(connected: true);
      final modules = FeatureModuleRegistry.parse(
        File(featureModuleCatalogAsset).readAsStringSync(),
      );
      await pumpLocalized(
        tester,
        FeatureModuleScope(modules: modules, child: const ImportView()),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('import_loyalty_cards')), findsOneWidget);
      expect(find.text('GROCERY INTEGRATIONS'), findsOneWidget);
      expect(find.text('Rema'), findsOneWidget);
      expect(find.byKey(const Key('import_sync_purchases')), findsNothing);
    },
  );

  testWidgets(
    'on Web, hides store linking when storePurchaseSync is off even if loyaltyCards is on',
    (tester) async {
      await registerImport(connected: true);
      final modules = FeatureModuleRegistry.parse(
        File(featureModuleCatalogAsset).readAsStringSync(),
        remoteEnabled: (key) => key != 'module_store_purchase_sync',
      );
      await pumpLocalized(
        tester,
        FeatureModuleScope(
          modules: modules,
          child: const ImportView(isWebOverride: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('import_loyalty_cards')), findsOneWidget);
      expect(find.text('GROCERY INTEGRATIONS'), findsNothing);
      expect(find.byKey(const Key('import_sync_purchases')), findsNothing);
    },
  );

  Future<void> openImportRoute(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(
          path: '/home',
          builder: (context, state) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => context.push('/import'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        ...captureRoutes,
      ],
    );
    addTearDown(router.dispose);
    await pumpLocalized(tester, null, routerConfig: router);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('opens /import as a fixed-width dialog on wide screens', (
    tester,
  ) async {
    await openImportRoute(tester, const Size(1200, 900));

    expect(find.byType(ImportView), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);
    final surface = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(Material),
    );
    expect(tester.getSize(surface.first).width, AdaptiveSheet.dialogWidth);
  });

  testWidgets('opens /import full-screen on compact screens', (tester) async {
    await openImportRoute(tester, const Size(390, 844));

    expect(find.byType(ImportView), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(tester.getSize(find.byType(ImportView)).width, 390);
  });
}
