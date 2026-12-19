import 'dart:async';

import 'package:camera_platform_interface/camera_platform_interface.dart'; // ignore: depend_on_referenced_packages
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/multi_scan_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/scan_stock_service.dart';
import 'package:foodsavr/views/barcode_scan_view.dart';
import 'package:foodsavr/widgets/product/multi_scan_panel.dart';
import 'package:go_router/go_router.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';

import '../../support/add_product_harness.dart';
import '../../support/localized_app.dart';

/// A fake camera that streams scripted frames and accepts flash toggles.
class _Camera extends CameraPlatform {
  final frames = StreamController<CameraImageData>.broadcast();
  FlashMode flashMode = FlashMode.off;

  @override
  Future<List<CameraDescription>> availableCameras() async => const [
    CameraDescription(
      name: 'back',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    ),
  ];

  @override
  Future<int> createCameraWithSettings(
    CameraDescription cameraDescription,
    MediaSettings mediaSettings,
  ) async => 1;

  @override
  Future<void> initializeCamera(
    int cameraId, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(
        CameraInitializedEvent(
          cameraId,
          640,
          480,
          ExposureMode.auto,
          false,
          FocusMode.auto,
          false,
        ),
      );

  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) => Stream.multi((_) {});

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      const Stream.empty();

  @override
  Widget buildPreview(int cameraId) => const SizedBox.shrink();

  @override
  bool supportsImageStreaming() => true;

  @override
  Stream<CameraImageData> onStreamedFrameAvailable(
    int cameraId, {
    CameraImageStreamOptions? options,
  }) => frames.stream;

  @override
  Future<void> setFlashMode(int cameraId, FlashMode mode) async {
    flashMode = mode;
  }

  @override
  Future<void> dispose(int cameraId) async {}
}

/// The real scanner service over a scripted decoder.
class _Decoder extends BarcodeScannerService {
  List<String> codes = [];

  @override
  Future<List<Barcode>> processImage(InputImage image) async => [
    for (final code in codes)
      Barcode(
        type: BarcodeType.text,
        format: BarcodeFormat.dataMatrix,
        displayValue: code,
        rawValue: code,
        rawBytes: null,
        boundingBox: Rect.zero,
        cornerPoints: [],
        value: null,
      ),
  ];

  @override
  Future<void> close() async {}
}

void main() {
  setUpAll(setUpLocalizedApp);
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('multi_scan_panel builds the list newest-last', (tester) async {
    final harness = AddProductHarness();
    await harness.register();
    final controller = MultiScanController(
      getIt<CatalogApi>(),
      getIt<InventoryApi>(),
      getIt<ScanStockService>(),
      'user',
    );
    addTearDown(controller.dispose);

    for (final (barcode, name) in [
      ('7038010000011', 'Oldest'),
      ('7038010000022', 'Middle'),
      ('7038010000033', 'Newest'),
    ]) {
      controller.batches.add(
        ScannedBatch(barcode, DateTime(2027, 1, 1), null)..name = name,
      );
    }

    await pumpLocalized(
      tester,
      Scaffold(
        body: MultiScanPanel(controller: controller, onDone: () {}),
      ),
    );

    final listView = tester.widget<ListView>(find.byType(ListView));
    expect(
      listView.reverse,
      isTrue,
      reason: 'reverse: true pins the viewport to the newest row',
    );

    // With reverse: true and the batches iterated in reverse, the newest
    // batch is the first child and sits at the bottom of the viewport.
    final tiles = find.byType(ListTile);
    expect(tiles, findsNWidgets(3));
    expect(
      find.descendant(of: tiles.first, matching: find.text('Newest')),
      findsOneWidget,
      reason: 'the newest batch is the first child, shown at the bottom',
    );
  });

  testWidgets(
    'barcode_scan_view shows a torch hint after a decode gap',
    (tester) async {
      final harness = AddProductHarness();
      await harness.register();

      final originalCamera = CameraPlatform.instance;
      final camera = _Camera();
      CameraPlatform.instance = camera;
      addTearDown(() async {
        CameraPlatform.instance = originalCamera;
        await camera.frames.close();
        await getIt.reset();
      });
      final decoder = _Decoder();
      getIt.registerSingleton<BarcodeScannerService>(decoder);

      final router = GoRouter(
        initialLocation: '/barcode-scan',
        routes: [
          GoRoute(
            path: '/barcode-scan',
            builder: (context, state) => const BarcodeScanView(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await pumpLocalized(tester, null, routerConfig: router);

      // No barcode is ever decoded. Pump until the torch hint appears.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(seconds: 1));
        if (find.text('Try turning on the torch').evaluate().isNotEmpty) break;
      }
      expect(find.text('Try turning on the torch'), findsOneWidget);
    },
    variant: android,
    skip: kIsWeb,
  );

  testWidgets(
    'barcode_scan_view does not suggest the torch when it is already on',
    (tester) async {
      final harness = AddProductHarness();
      await harness.register();

      final originalCamera = CameraPlatform.instance;
      final camera = _Camera();
      CameraPlatform.instance = camera;
      addTearDown(() async {
        CameraPlatform.instance = originalCamera;
        await camera.frames.close();
        await getIt.reset();
      });
      final decoder = _Decoder();
      getIt.registerSingleton<BarcodeScannerService>(decoder);

      final router = GoRouter(
        initialLocation: '/barcode-scan',
        routes: [
          GoRoute(
            path: '/barcode-scan',
            builder: (context, state) => const BarcodeScanView(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await pumpLocalized(tester, null, routerConfig: router);

      // Turn the torch on before the gap elapses.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 200));
        final flash = find.byIcon(Icons.flash_off);
        if (flash.evaluate().isNotEmpty) {
          await tester.tap(flash);
          await tester.pump();
          break;
        }
      }
      expect(camera.flashMode, FlashMode.torch);

      // Pump well past the torch-hint delay. The torch hint must not appear;
      // the focus hint takes over instead.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(seconds: 1));
        if (find.text('Try turning on the torch').evaluate().isNotEmpty) break;
      }
      expect(find.text('Try turning on the torch'), findsNothing);
    },
    variant: android,
    skip: kIsWeb,
  );
}
