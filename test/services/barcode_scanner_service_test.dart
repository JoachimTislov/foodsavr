import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/services/open_food_facts_client.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

CameraCapability camera() {
  final preference = CameraPreferenceService();
  return CameraCapability(preference, CameraPermissionService(preference));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    BarcodeScannerService.refreshCameraDetection();
  });

  test('camera scanning is supported only on Android and iOS', () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        BarcodeScannerService.supportsCameraScanning,
        platform == TargetPlatform.android || platform == TargetPlatform.iOS,
        reason: '$platform',
      );
    }
  });

  test('hasCamera is false where camera scanning is unsupported', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(await camera().hasCamera(), isFalse);
    expect(await camera().hasTextScanner(), isFalse);
  });

  test('the web scanner exists only in browsers', () {
    expect(BarcodeScannerService.supportsWebScanning, kIsWeb);
    expect(
      BarcodeScannerService.supportsLiveScanning,
      BarcodeScannerService.supportsCameraScanning || kIsWeb,
    );
  });

  test('hasCamera follows the camera setting and a refresh', () async {
    const channel = MethodChannel('plugins.flutter.io/camera');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var cameras = <Object>[
      {'name': 'back', 'lensFacing': 'back', 'sensorOrientation': 90},
    ];
    messenger.setMockMethodCallHandler(channel, (_) async => cameras);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    expect(await camera().hasCamera(), isTrue);

    // The setting applies at once, in both directions.
    await CameraPreferenceService().setEnabled(false);
    expect(await camera().hasCamera(), isFalse);
    await CameraPreferenceService().setEnabled(true);
    expect(await camera().hasCamera(), isTrue);

    // The hardware answer is cached until a refresh.
    cameras = [];
    expect(await camera().hasCamera(), isTrue);
    BarcodeScannerService.refreshCameraDetection();
    expect(await camera().hasCamera(), isFalse);
  });

  group('unified ingestion pipeline', () {
    const catalog = [
      CatalogProduct(
        id: 'cat-milk',
        name: 'Tine Helmelk',
        barcode: '7038010000737',
      ),
      CatalogProduct(id: 'cat-bread', name: 'Grovbrød'),
    ];

    late BarcodeScannerService service;

    setUp(() {
      service = BarcodeScannerService(pipeline: IngestionPipeline());
    });

    test('exact catalog barcode match short-circuits at confidence 1.0 without '
        'calling external lookup', () async {
      var lookupCalls = 0;
      final saved = <Product>[];

      final result = await service.ingestBarcode(
        '7038-0100-00737',
        userId: 'user-1',
        catalog: catalog,
        lookupByBarcode: (_) async {
          lookupCalls++;
          return null;
        },
        saveProduct: (product) async {
          final created = product.copyWith(id: 'saved-1');
          saved.add(created);
          return created;
        },
      );

      expect(lookupCalls, 0);
      expect(result.evaluated.isAccepted, isTrue);
      expect(result.evaluated.decision, ConfidenceDecision.autoAdd);
      expect(result.evaluated.match.confidence, 1.0);
      expect(result.evaluated.item?.matchedProductId, 'cat-milk');
      expect(result.savedProduct?.id, 'saved-1');
      expect(result.savedProduct?.name, 'Tine Helmelk');
      expect(result.savedProduct?.barcode, '7038010000737');
      expect(saved, hasLength(1));
    });

    test('exact external lookup match short-circuits at confidence 1.0 and '
        'preserves Open Food Facts tags and shelf life', () async {
      final result = await service.ingestBarcode(
        '7038010000999',
        userId: 'user-1',
        catalog: catalog,
        lookupByBarcode: (barcode) async => OffProductData(
          name: 'Tine Yoghurt Naturell',
          barcode: barcode,
          imageUrl: 'https://example.test/yogurt.jpg',
          tags: const ['en:yogurts'],
        ),
        saveProduct: (product) async => product.copyWith(id: 'off-1'),
      );

      expect(result.evaluated.isAccepted, isTrue);
      expect(result.evaluated.match.confidence, 1.0);
      expect(result.evaluated.shelfLifeDays, 14);
      expect(result.savedProduct?.name, 'Tine Yoghurt Naturell');
      expect(result.savedProduct?.imageUrl, 'https://example.test/yogurt.jpg');
      expect(result.savedProduct?.tags, ['en:yogurts']);
    });

    test(
      'no barcode match falls through to pipeline for name-based matching',
      () async {
        var writeCalls = 0;

        // Exact name match -> accepted and written
        final accepted = await service.ingestBarcode(
          '7038010000999',
          userId: 'user-1',
          catalog: catalog,
          lookupByBarcode: (_) async => null,
          fallbackName: '2 STK TINE HELMELK',
          saveProduct: (product) async {
            writeCalls++;
            return product.copyWith(id: 'name-1');
          },
        );
        expect(accepted.evaluated.isAccepted, isTrue);
        expect(accepted.evaluated.item?.matchedProductId, 'cat-milk');
        expect(accepted.savedProduct?.id, 'name-1');
        expect(writeCalls, 1);

        // Partial name match -> pending confirmation, NO inventory write
        final pending = await service.ingestBarcode(
          '7038010000999',
          userId: 'user-1',
          catalog: catalog,
          lookupByBarcode: (_) async => null,
          fallbackName: 'Helmelk',
          saveProduct: (product) async {
            writeCalls++;
            return product;
          },
        );
        expect(pending.evaluated.isPending, isTrue);
        expect(pending.needsConfirmation, isTrue);
        expect(pending.evaluated.decision, ConfidenceDecision.confirm);
        expect(pending.savedProduct, isNull);
        expect(writeCalls, 1);

        // Unmatched barcode with no usable name -> held/rejected, NO write
        final held = await service.ingestBarcode(
          '7038010000999',
          userId: 'user-1',
          catalog: catalog,
          lookupByBarcode: (_) async => null,
          saveProduct: (product) async {
            writeCalls++;
            return product;
          },
        );
        expect(held.evaluated.isRejected, isTrue);
        expect(
          held.evaluated.rejectionReason,
          IngestionRejectionReason.lowConfidence,
        );
        expect(held.savedProduct, isNull);
        expect(writeCalls, 1);
      },
    );

    test(
      'parses GS1 Data Matrix barcode and applies confirmed printed expiry',
      () async {
        const gs1Payload = '(01)07038010000737(17)270315';

        final result = await service.ingestBarcode(
          gs1Payload,
          userId: 'user-1',
          catalog: catalog,
          saveProduct: (product) async => product.copyWith(id: 'gs1-1'),
        );

        expect(result.evaluated.isAccepted, isTrue);
        expect(result.evaluated.match.confidence, 1.0);
        expect(result.confirmedExpiry, DateTime(2027, 3, 15));
        expect(result.savedProduct?.expiries.single.estimated, isFalse);
        expect(
          result.savedProduct?.expiries.single.expirationDate,
          DateTime(2027, 3, 15),
        );
      },
    );

    test('rejects invalid barcode without calling lookup or writer', () async {
      var lookupCalls = 0;
      var writeCalls = 0;

      final result = await service.ingestBarcode(
        'not-a-barcode!',
        userId: 'user-1',
        catalog: catalog,
        lookupByBarcode: (_) async {
          lookupCalls++;
          return null;
        },
        saveProduct: (product) async {
          writeCalls++;
          return product;
        },
      );

      expect(result.evaluated.outcome, IngestionOutcome.rejected);
      expect(
        result.evaluated.rejectionReason,
        IngestionRejectionReason.invalidInput,
      );
      expect(result.evaluated.isInvalid, isTrue);
      expect(result.savedProduct, isNull);
      expect(lookupCalls, 0);
      expect(writeCalls, 0);
    });

    test(
      'replay skips duplicate writes and failed writes allow retry',
      () async {
        final seen = <String>{};
        var writes = 0;

        // First attempt fails to write -> barcode is not marked seen.
        final failed = await service.ingestBarcode(
          '7038010000737',
          userId: 'user-1',
          catalog: catalog,
          seenBarcodes: seen,
          saveProduct: (_) async {
            writes++;
            throw Exception('write failed');
          },
        );
        expect(failed.writeFailed, isTrue);
        expect(failed.error, isNotNull);
        expect(failed.savedProduct, isNull);
        expect(seen, isEmpty);
        expect(writes, 1);

        // Retry succeeds and marks barcode seen.
        final retried = await service.ingestBarcode(
          '7038010000737',
          userId: 'user-1',
          catalog: catalog,
          seenBarcodes: seen,
          saveProduct: (product) async {
            writes++;
            return product.copyWith(id: 'saved-retry');
          },
        );
        expect(retried.writeFailed, isFalse);
        expect(retried.savedProduct?.id, 'saved-retry');
        expect(seen, contains('7038010000737'));
        expect(writes, 2);

        // Replay is skipped without invoking writer.
        final replay = await service.ingestBarcode(
          '7038010000737',
          userId: 'user-1',
          catalog: catalog,
          seenBarcodes: seen,
          saveProduct: (product) async {
            writes++;
            return product;
          },
        );
        expect(replay.alreadyAdded, isTrue);
        expect(replay.savedProduct, isNull);
        expect(writes, 2);
      },
    );

    test('a preview without saveProduct does not mark the barcode', () async {
      final seen = <String>{};
      final preview = await service.ingestBarcode(
        '7038010000737',
        userId: 'user-1',
        catalog: catalog,
        seenBarcodes: seen,
      );
      expect(preview.product, isNotNull);
      expect(seen, isEmpty);

      var writes = 0;
      final saved = await service.ingestBarcode(
        '7038010000737',
        userId: 'user-1',
        catalog: catalog,
        seenBarcodes: seen,
        saveProduct: (product) async {
          writes++;
          return product;
        },
      );
      expect(saved.alreadyAdded, isFalse);
      expect(writes, 1);
    });

    test('overlapping scans of one barcode save it once, and a failed save '
        'stays retryable', () async {
      final seen = <String>{};
      final gate = Completer<void>();
      var writes = 0;
      Future<Product> failing(Product product) async {
        writes++;
        await gate.future;
        throw Exception('write failed');
      }

      final first = service.ingestBarcode(
        '7038010000737',
        userId: 'user-1',
        catalog: catalog,
        seenBarcodes: seen,
        saveProduct: failing,
      );
      final second = service.ingestBarcode(
        '7038010000737',
        userId: 'user-1',
        catalog: catalog,
        seenBarcodes: seen,
        saveProduct: failing,
      );
      gate.complete();
      final results = await Future.wait([first, second]);

      expect(writes, 1);
      expect(results.first.writeFailed, isTrue);
      expect(results.last.alreadyAdded, isTrue);
      expect(seen, isEmpty);

      final retried = await service.ingestBarcode(
        '7038010000737',
        userId: 'user-1',
        catalog: catalog,
        seenBarcodes: seen,
        saveProduct: (product) async => product,
      );
      expect(retried.savedProduct, isNotNull);
      expect(seen, contains('7038010000737'));
    });

    test('a scanned product is not marked as an open receipt line', () async {
      final result = await service.ingestBarcode(
        '7038010000737',
        userId: 'user-1',
        catalog: catalog,
        fallbackName: 'Brød',
      );

      expect(result.product?.receiptLineName, isNull);
      expect(result.product?.openReceiptUnits, 0);
      expect(result.evaluated.input.metadata.rawLineName, 'Brød');
      expect(result.evaluated.inferredCategory, FoodCategory.dairy);
    });
  });
}
