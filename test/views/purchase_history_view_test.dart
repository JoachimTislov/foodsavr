import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/app/routes.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/purchase_observed.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/history/api.dart';
import 'package:foodsavr/domains/history/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/purchase_history_service.dart';
import 'package:foodsavr/views/purchase_history_view.dart';
import 'package:foodsavr/widgets/history/purchase_history_tile.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/test_translation_loader.dart';

class _Auth extends Mock implements IAuthService {}

class _Purchases extends PurchaseHistoryService {
  _Purchases(this.entries) : super(Logger(level: Level.off));

  final List<Map<String, dynamic>> entries;

  @override
  Future<List<Map<String, dynamic>>> load(String userId) async => entries;
}

const _owner = OwnerId('user');
final _at = DateTime.utc(2026, 3, 2, 12);

PurchaseRecorded _receiptTrip() => PurchaseRecorded(
  eventId: 'purchase:receipt:trip',
  ownerId: _owner,
  occurredAt: _at,
  observation: PurchaseObserved(
    observationId: 'purchase:receipt:trip',
    ownerId: _owner,
    occurredAt: _at,
    items: const [
      PurchasedItem(
        product: ProductSnapshot(productId: ProductId('milk'), name: 'Milk'),
        quantity: 2,
        unitPrice: 25.5,
        currency: 'NOK',
      ),
      PurchasedItem(
        product: ProductSnapshot(
          productId: ProductId('bag'),
          name: 'Paper bag',
        ),
        quantity: 1,
      ),
    ],
  ),
);

ItemBought _listBuy() => ItemBought(
  eventId: 'buy-1',
  ownerId: _owner,
  occurredAt: _at,
  listEntryId: const ListEntryId('entry-1'),
  line: const StockLine(
    product: ProductSnapshot(
      productId: ProductId('oats'),
      name: 'Shopping oats',
    ),
    quantity: 1,
  ),
);

PurchaseRecorded _otherOwner() => PurchaseRecorded(
  eventId: 'purchase:receipt:other',
  ownerId: const OwnerId('other'),
  occurredAt: _at,
  observation: PurchaseObserved(
    observationId: 'purchase:receipt:other',
    ownerId: const OwnerId('other'),
    occurredAt: _at,
    items: const [
      PurchasedItem(
        product: ProductSnapshot(
          productId: ProductId('other-milk'),
          name: 'Other milk',
        ),
        quantity: 1,
        unitPrice: 10,
        currency: 'NOK',
      ),
    ],
  ),
);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    EasyLocalization.logger.enableLevels = [];
    await initializeDateFormatting('en', null);
    await EasyLocalization.ensureInitialized();
  });

  setUp(() => getIt.reset());

  tearDown(() => getIt.reset());

  /// Reports [present] as whether the device has a camera.
  void mockCameras(WidgetTester tester, {bool present = true}) {
    const channel = MethodChannel('plugins.flutter.io/camera');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        if (present)
          {'name': 'back', 'lensFacing': 'back', 'sensorOrientation': 90},
      ],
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

  Future<void> pump(
    WidgetTester tester, {
    List<DomainEvent> events = const [],
    List<Map<String, dynamic>> local = const [],
    FeatureModuleRegistry? modules,
    bool camera = true,
  }) async {
    mockCameras(tester, present: camera);
    final history = FakeHistoryApi()..recorded.addAll(events);
    final auth = _Auth();
    when(() => auth.getUserId()).thenReturn('user');
    final cameraPreference = CameraPreferenceService();
    getIt
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<HistoryApi>(history)
      ..registerSingleton<PurchaseHistoryService>(_Purchases(local))
      ..registerSingleton<CameraCapability>(
        CameraCapability(
          cameraPreference,
          CameraPermissionService(cameraPreference),
        ),
      );
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        fallbackLocale: const Locale('en'),
        assetLoader: TestTranslationLoader(),
        child: Builder(
          builder: (context) => MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: modules == null
                ? const PurchaseHistoryView()
                : FeatureModuleScope(
                    modules: modules,
                    child: const PurchaseHistoryView(),
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectNoAdvice() {
    expect(find.textContaining('Buy again'), findsNothing);
    expect(find.textContaining('buy again'), findsNothing);
    expect(find.text('Suggested for your shopping list'), findsNothing);
    expect(find.textContaining('Add to list'), findsNothing);
    expect(find.textContaining('Usual items'), findsNothing);
  }

  test('purchase history is registered on the dashboard', () {
    final dashboard = shellBranches
        .expand((branch) => branch.routes)
        .whereType<GoRoute>()
        .singleWhere((route) => route.path == '/dashboard');
    expect(
      dashboard.routes.whereType<GoRoute>().map((route) => route.path),
      contains(PurchaseHistoryView.segment),
    );
  });

  testWidgets('a kept receipt line shows name, time, source, and spend', (
    tester,
  ) async {
    await pump(
      tester,
      events: [_receiptTrip(), _listBuy(), _otherOwner()],
      local: [
        {
          'name': 'Weekly bananas',
          'source': PurchaseSource.manual.name,
          'purchasedAt': _at.toIso8601String(),
        },
      ],
    );

    expect(find.text('Purchase history'), findsOneWidget);
    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Paper bag'), findsOneWidget);
    expect(find.text('Receipt'), findsNWidgets(2));
    expect(find.text('51.00 NOK'), findsOneWidget);
    expect(
      find.text(DateFormat.yMMMd('en').add_Hm().format(_at.toLocal())),
      findsNWidgets(2),
    );
    expect(find.text('Shopping oats'), findsNothing);
    expect(find.text('Weekly bananas'), findsNothing);
    expect(find.text('Other milk'), findsNothing);
    expect(find.byType(PurchaseHistoryTile), findsNWidgets(2));
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
      expect(tile.onTap, isNull);
    }
    expectNoAdvice();
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('a connected store purchase shows the chain and the spend', (
    tester,
  ) async {
    await pump(
      tester,
      events: [
        PurchaseRecorded(
          eventId: 'purchase:rema:tx-9',
          ownerId: _owner,
          occurredAt: _at,
          observation: PurchaseObserved(
            observationId: 'purchase:rema:tx-9',
            ownerId: _owner,
            occurredAt: _at,
            store: 'Rema 1000',
            items: const [
              PurchasedItem(
                product: ProductSnapshot(
                  productId: ProductId('yogurt'),
                  name: 'Yogurt',
                ),
                quantity: 1,
                unitPrice: 32,
                currency: 'NOK',
              ),
            ],
          ),
        ),
        PurchaseRecorded(
          eventId: 'purchase:coop:tx-1',
          ownerId: _owner,
          occurredAt: DateTime.utc(2026, 3, 1, 12),
          observation: PurchaseObserved(
            observationId: 'purchase:coop:tx-1',
            ownerId: _owner,
            occurredAt: DateTime.utc(2026, 3, 1, 12),
            items: const [
              PurchasedItem(
                product: ProductSnapshot(
                  productId: ProductId('cheese'),
                  name: 'Cheese',
                ),
                quantity: 1,
                unitPrice: 40,
                currency: 'NOK',
              ),
            ],
          ),
        ),
      ],
    );

    expect(find.text('Yogurt'), findsOneWidget);
    expect(find.text('Rema 1000'), findsOneWidget);
    expect(find.text('32.00 NOK'), findsOneWidget);
    expect(find.text('Cheese'), findsOneWidget);
    expect(find.text('Connected store'), findsOneWidget);
    expectNoAdvice();
  });

  testWidgets('a device receipt line appears without a spend', (tester) async {
    await pump(
      tester,
      local: [
        {
          'name': 'Bread',
          'source': PurchaseSource.receipt.name,
          'purchasedAt': _at.toIso8601String(),
        },
      ],
    );

    expect(find.text('Bread'), findsOneWidget);
    expect(find.text('Receipt'), findsOneWidget);
    expect(find.textContaining('NOK'), findsNothing);
    expectNoAdvice();
  });

  testWidgets('an empty history offers ingest and no suggestions', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('No purchases yet'), findsOneWidget);
    expect(
      find.text(
        'Scan a receipt to see what you bought. Connecting a store is available in Settings; store purchases appear here once they are recorded.',
      ),
      findsOneWidget,
    );
    expect(find.text('Scan Receipt'), findsOneWidget);
    expect(find.text('Connect a store'), findsOneWidget);
    expect(find.byType(PurchaseHistoryTile), findsNothing);
    expect(find.byType(ListTile), findsNothing);
    expectNoAdvice();
  });

  testWidgets('an empty history without a camera hides the scan action', (
    tester,
  ) async {
    await pump(tester, camera: false);

    expect(find.text('No purchases yet'), findsOneWidget);
    expect(find.text('Scan Receipt'), findsNothing);
    expect(find.text('Connect a store'), findsOneWidget);
    expectNoAdvice();
  });

  testWidgets('fits a compact window without overflowing', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pump(
      tester,
      events: [
        PurchaseRecorded(
          eventId: 'purchase:rema:tx-9',
          ownerId: _owner,
          occurredAt: _at,
          observation: PurchaseObserved(
            observationId: 'purchase:rema:tx-9',
            ownerId: _owner,
            occurredAt: _at,
            store: 'Rema 1000',
            items: const [
              PurchasedItem(
                product: ProductSnapshot(
                  productId: ProductId('yogurt'),
                  name: 'Whole milk yogurt',
                ),
                quantity: 1,
                unitPrice: 32,
                currency: 'NOK',
              ),
            ],
          ),
        ),
      ],
    );

    expect(find.text('Whole milk yogurt'), findsOneWidget);
    expect(find.text('Rema 1000'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'hides receipt scanning and store sync while those modules are off',
    (tester) async {
      final catalog = File(featureModuleCatalogAsset).readAsStringSync();
      await pump(
        tester,
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => key != 'module_receipt_scan',
        ),
      );

      expect(find.text('No purchases yet'), findsOneWidget);
      expect(find.text('Scan Receipt'), findsNothing);
      expect(find.text('Connect a store'), findsNothing);
      expectNoAdvice();
    },
  );
}
