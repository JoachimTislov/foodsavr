import 'dart:async';

import 'package:camera_platform_interface/camera_platform_interface.dart'; // ignore: depend_on_referenced_packages
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:core/core.dart' show ObservedShelfLife;
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/views/barcode_scan_view.dart';
import 'package:go_router/go_router.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:mocktail/mocktail.dart';

import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

class _Camera extends CameraPlatform {
  final frames = StreamController<CameraImageData>.broadcast();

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
  Future<void> dispose(int cameraId) async {}
}

/// Records every input the shared pipeline evaluates.
class _SpyPipeline extends IngestionPipeline {
  final inputs = <IngestedItem>[];

  @override
  IngestedItem ingest(
    IngestionInput input, {
    Iterable<CatalogProduct> catalog = const [],
  }) {
    final evaluated = super.ingest(input, catalog: catalog);
    inputs.add(evaluated);
    return evaluated;
  }
}

/// The real scanner service over a scripted decoder.
class _Decoder extends BarcodeScannerService {
  _Decoder(IngestionPipeline pipeline) : super(pipeline: pipeline);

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
  const a = '(01)00036000291452(17)270301';
  const b = '(01)04006381333931(17)270301';
  late AddProductHarness harness;
  late _Camera camera;
  late _Decoder decoder;
  late _SpyPipeline pipeline;
  bool? result;

  setUp(() async {
    result = null;
    harness = AddProductHarness();
    await harness.register();
    harness.repository.products.addAll([
      const Product(
        id: 'milk',
        name: 'Milk',
        description: '',
        userId: 'user',
        barcode: '0036000291452',
      ),
      const Product(
        id: 'bread',
        name: 'Bread',
        description: '',
        userId: 'user',
        barcode: '4006381333931',
      ),
    ]);
    const owner = OwnerId('user');
    harness.catalogue.personal['user'] = {
      'milk': const CatalogueEntry(
        id: 'milk',
        ownerId: owner,
        name: 'Milk',
        barcode: '0036000291452',
      ),
      'bread': const CatalogueEntry(
        id: 'bread',
        ownerId: owner,
        name: 'Bread',
        barcode: '4006381333931',
      ),
    };
    final originalCamera = CameraPlatform.instance;
    camera = _Camera();
    CameraPlatform.instance = camera;
    addTearDown(() async {
      CameraPlatform.instance = originalCamera;
      await camera.frames.close();
      await getIt.reset();
    });
    pipeline = _SpyPipeline();
    decoder = _Decoder(pipeline);
    getIt.registerSingleton<BarcodeScannerService>(decoder);
  });

  Future<void> openScanner(WidgetTester tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => TextButton(
            onPressed: () async {
              result = await context.push<bool>('/barcode-scan');
            },
            child: const Text('Open scanner'),
          ),
        ),
        GoRoute(
          path: '/barcode-scan',
          builder: (context, state) =>
              const BarcodeScanView(collectionId: 'inv'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await pumpLocalized(tester, null, routerConfig: router);
    await tester.tap(find.text('Open scanner'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Scan several'));
    await tester.pump();
  }

  Future<void> frame(WidgetTester tester, List<String> codes) async {
    decoder.codes = codes;
    camera.frames.add(
      CameraImageData(
        format: const CameraImageFormat(ImageFormatGroup.nv21, raw: 17),
        planes: [CameraImagePlane(bytes: Uint8List(6), bytesPerRow: 2)],
        height: 2,
        width: 2,
      ),
    );
    await tester.pump();
  }

  Finder quantity(String product, int count) => find.descendant(
    of: find.widgetWithText(ListTile, product),
    matching: find.text('$count'),
  );

  testWidgets(
    'live scanner counts deliberate repeat scans immediately',
    (tester) async {
      await openScanner(tester);
      await frame(tester, [a]);
      await frame(tester, [a]);
      expect(quantity('Milk', 1), findsOneWidget);

      await frame(tester, [b]);
      await frame(tester, [a]);
      expect(find.byType(ListTile), findsNWidgets(2));
      expect(quantity('Milk', 2), findsOneWidget);
      expect(quantity('Bread', 1), findsOneWidget);

      await frame(tester, []);
      await frame(tester, [a]);
      expect(quantity('Milk', 2), findsOneWidget);

      await frame(tester, []);
      await frame(tester, []);
      await frame(tester, [a]);
      await frame(tester, [a]);
      expect(quantity('Milk', 3), findsOneWidget);
    },
    variant: android,
    skip: kIsWeb,
  );

  testWidgets(
    'Done saves both printed dates in one product write',
    (tester) async {
      final collections = getIt<CollectionService>();
      when(
        () => collections.addProductsToCollection(any(), any()),
      ).thenAnswer((_) async {});
      await openScanner(tester);
      await frame(tester, [a]);
      await frame(tester, ['(01)00036000291452(17)270302']);
      expect(quantity('Milk', 1), findsNWidgets(2));

      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await tester.pumpAndSettle();

      expect(result, isTrue);
      expect(harness.repository.writes, 0);
      final stock = await harness.inventory.listEntries(const OwnerId('user'));
      expect(
        {
          for (final entry in stock.where((entry) => entry.expiryDate != null))
            entry.expiryDate!: entry.quantity,
        },
        {DateTime.utc(2027, 3, 1): 1, DateTime.utc(2027, 3, 2): 1},
      );
      expect(stock.every((entry) => entry.locationId == 'inv'), isTrue);
    },
    variant: android,
    skip: kIsWeb,
  );

  testWidgets(
    'a scanned barcode known to Open Food Facts is named and given an '
    'inferred shelf life by the pipeline',
    (tester) async {
      harness.openFoodFacts.known['7038010000737'] = 'Tine Helmelk';
      final collections = getIt<CollectionService>();
      when(
        () => collections.addProductsToCollection(any(), any()),
      ).thenAnswer((_) async {});
      await openScanner(tester);
      await frame(tester, ['7038010000737']);
      await tester.pumpAndSettle();

      expect(quantity('Tine Helmelk', 1), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await tester.pumpAndSettle();

      expect(result, isTrue);
      final stock = await harness.inventory.listEntries(const OwnerId('user'));
      final created = stock.single;
      expect(created.product.name, 'Tine Helmelk');
      expect(created.estimated, isTrue);
      expect(created.quantity, 1);
      final registered = created.registeredAt!.toLocal();
      final expected = ObservedShelfLife.expiryDate(registered, 7);
      expect(
        created.expiryDate,
        DateTime.utc(expected.year, expected.month, expected.day),
      );
    },
    variant: android,
    skip: kIsWeb,
  );
}
