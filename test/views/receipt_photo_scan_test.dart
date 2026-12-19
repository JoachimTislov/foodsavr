import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/pending_items_controller.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/receipt_ingestion_service.dart';
import 'package:foodsavr/services/receipt_ocr/ocr_page_layout.dart';
import 'package:foodsavr/services/receipt_ocr/receipt_photo_reader.dart';
import 'package:foodsavr/views/batch_expiry_view.dart';
import 'package:foodsavr/views/pending_items_view.dart';
import 'package:foodsavr/views/receipt_scan_view.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/widgets/product/expiries_section.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:receipt_recognition/receipt_recognition.dart';

import '../helpers/fake_receipt_repository.dart';
import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

class _Ingestion extends Mock implements ReceiptIngestionService {}

class _FakeReceipt extends Fake implements RecognizedReceipt {}

class _Reader implements ReceiptPhotoReader {
  final List<ReceiptPhotoSource> requests = [];
  Object? error;

  @override
  bool get isSupported => true;

  @override
  Future<RecognizedText?> read(
    ReceiptPhotoSource source, {
    void Function(double progress)? onProgress,
  }) async {
    requests.add(source);
    if (error case final error?) throw error;
    return recognizedTextFromOcrPage(
      jsonDecode(File('test/fixtures/receipt_ocr_page.json').readAsStringSync())
          as Map<String, dynamic>,
    );
  }
}

void main() {
  late AddProductHarness harness;
  late _Ingestion ingestion;
  late _Reader reader;
  ValueChanged<List<Product>>? onIngested;

  setUpAll(() async {
    await setUpLocalizedApp();
    registerFallbackValue(_FakeReceipt());
    ReceiptTextProcessor.debugRunSynchronouslyForTests = true;
  });
  setUp(() async {
    harness = AddProductHarness();
    await harness.register();
    ingestion = _Ingestion();
    getIt
      ..registerSingleton<ReceiptIngestionService>(ingestion)
      ..registerSingleton<PendingItemsController>(
        PendingItemsController(
          ingestion,
          getIt<ProductService>(),
          FakeReceiptRepository(),
          Logger(level: Level.off),
        ),
      );
    reader = _Reader();
    onIngested = null;
  });
  tearDown(() => getIt.reset());

  Future<void> pump(
    WidgetTester tester, {
    FeatureModuleRegistry? modules,
  }) async {
    harness.useTallWindow(tester);
    final host = Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => ReceiptScanView.show(
            context,
            userId: 'user',
            photoReader: reader,
            onIngested: onIngested,
          ),
          child: const Text('open'),
        ),
      ),
    );
    await pumpLocalized(
      tester,
      modules == null
          ? host
          : FeatureModuleScope(modules: modules, child: host),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a photo is read, checked and added without left-out items', (
    tester,
  ) async {
    when(
      () => ingestion.ingestReceiptDetailed(
        any(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: any(named: 'excluded'),
        catalog: any(named: 'catalog'),
      ),
    ).thenAnswer(
      (_) async => const ReceiptIngestionResult(
        savedProducts: [
          Product(id: 'p1', name: 'Bananas', description: '', userId: 'user'),
        ],
        failedItems: 0,
        collectionId: 'inv',
      ),
    );
    await pump(tester);
    expect(find.text('Camera scanning is not available'), findsNothing);

    await tester.tap(find.text('Take photo'));
    await tester.pumpAndSettle();

    expect(reader.requests, [ReceiptPhotoSource.camera]);
    expect(find.text('BANANER'), findsOneWidget);
    expect(find.textContaining('Receipt total:'), findsOneWidget);

    await tester.tap(find.byTooltip('Leave out this item').first);
    await tester.pumpAndSettle();
    expect(find.text('LETTMELK 1L'), findsNothing);

    await tester.tap(find.text('Add items to inventory'));
    await tester.pumpAndSettle();

    final captured = verify(
      () => ingestion.ingestReceiptDetailed(
        captureAny(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: captureAny(named: 'excluded'),
        catalog: any(named: 'catalog'),
      ),
    ).captured;
    // The whole receipt identifies it; the left-out item is only skipped.
    final receipt = captured[0] as RecognizedReceipt;
    final excluded = captured[1] as Set<RecognizedPosition>;
    expect(receipt.positions, hasLength(4));
    expect(excluded.single.product.formattedValue, 'LETTMELK 1L');

    await tester.tap(find.text('Register what you already have'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<BatchExpiryView>(find.byType(BatchExpiryView)).collectionId,
      'inv',
    );
  });

  testWidgets('lines held back for review open the review after adding', (
    tester,
  ) async {
    final reported = <Product>[];
    onIngested = reported.addAll;
    final held = IngestionPipeline().ingest(
      const IngestionInput(
        id: 'receipt:rema:hash:1',
        rawName: 'LETTMELK 1L',
        source: IngestionSource.receipt,
      ),
      catalog: const [],
    );
    when(
      () => ingestion.ingestReceiptDetailed(
        any(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: any(named: 'excluded'),
        catalog: any(named: 'catalog'),
      ),
    ).thenAnswer(
      (_) async => ReceiptIngestionResult(
        savedProducts: const [
          Product(id: 'p1', name: 'Bananas', description: '', userId: 'user'),
        ],
        failedItems: 0,
        collectionId: 'inv',
        rejectedItems: [held],
      ),
    );
    await pump(tester);

    await tester.tap(find.text('Take photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add items to inventory'));
    await tester.pumpAndSettle();

    expect(find.byType(ReceiptScanView), findsNothing);
    expect(find.byType(PendingItemsView), findsOneWidget);
    expect(find.text('LETTMELK 1L'), findsOneWidget);
    expect(find.text('Added 1 item. 1 item needs a check.'), findsOneWidget);
    expect(reported.map((p) => p.id), ['p1']);

    when(
      () => ingestion.ingestReceiptDetailed(
        any(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: any(named: 'excluded'),
      ),
    ).thenAnswer(
      (_) async => const ReceiptIngestionResult(
        savedProducts: [
          Product(id: 'p2', name: 'Milk', description: '', userId: 'user'),
        ],
        failedItems: 0,
      ),
    );
    await tester.tap(find.text('Add 1 item'));
    await tester.pumpAndSettle();

    // The scan's caller also hears about lines added from the review.
    expect(reported.map((p) => p.id), ['p1', 'p2']);
    expect(find.byType(PendingItemsView), findsNothing);
  });

  testWidgets('a receipt held back entirely opens the review, not an error', (
    tester,
  ) async {
    final held = IngestionPipeline().ingestBatch(
      [
        for (final (line, name) in ['BANANER', 'LETTMELK 1L'].indexed)
          IngestionInput(
            id: 'receipt:rema:hash:$line',
            rawName: name,
            source: IngestionSource.receipt,
          ),
      ],
      catalog: const [CatalogProduct(id: 'x', name: 'Kaffe')],
    );
    when(
      () => ingestion.ingestReceiptDetailed(
        any(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: any(named: 'excluded'),
        catalog: any(named: 'catalog'),
      ),
    ).thenAnswer(
      (_) async => ReceiptIngestionResult(
        savedProducts: const [],
        failedItems: 0,
        rejectedItems: held.rejected,
      ),
    );
    await pump(tester);

    await tester.tap(find.text('Take photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add items to inventory'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Failed to add'), findsNothing);
    expect(find.byType(PendingItemsView), findsOneWidget);
    expect(find.text('2 items need a check.'), findsOneWidget);
  });

  testWidgets('a failed read explains itself and can be retried', (
    tester,
  ) async {
    reader.error = StateError('offline');
    await pump(tester);

    await tester.tap(find.text('Choose a picture'));
    await tester.pumpAndSettle();

    expect(find.textContaining('could not be read'), findsOneWidget);
    reader.error = null;
    await tester.tap(find.text('Take photo'));
    await tester.pumpAndSettle();
    expect(find.text('BANANER'), findsOneWidget);
  });

  testWidgets('the camera setting also covers photos', (tester) async {
    await harness.preference.setEnabled(false);
    await pump(tester);
    await tester.pumpAndSettle();

    expect(find.text('Take photo'), findsNothing);
    await tester.tap(find.text('Enable camera'));
    await tester.pumpAndSettle();

    expect(find.text('Take photo'), findsOneWidget);
  });

  for (final scanning in [true, false]) {
    testWidgets(
      'snackbar BatchExpiryView keeps barcodeScan=$scanning across root navigator',
      (tester) async {
        harness.mockDeviceCamera(tester);
        when(
          () => ingestion.ingestReceiptDetailed(
            any(),
            'user',
            collectionId: any(named: 'collectionId'),
            excluded: any(named: 'excluded'),
            catalog: any(named: 'catalog'),
          ),
        ).thenAnswer(
          (_) async => const ReceiptIngestionResult(
            savedProducts: [
              Product(
                id: 'p1',
                name: 'Bananas',
                description: '',
                userId: 'user',
              ),
            ],
            failedItems: 0,
            collectionId: 'inv',
          ),
        );
        final catalog = File(featureModuleCatalogAsset).readAsStringSync();
        final modules = FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => scanning || key != 'module_barcode_scan',
        );
        await pump(tester, modules: modules);

        await tester.tap(find.text('Take photo'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add items to inventory'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Register what you already have'));
        await tester.pumpAndSettle();

        expect(find.byType(BatchExpiryView), findsOneWidget);
        expect(
          find.text('Scan product'),
          scanning ? findsOneWidget : findsNothing,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  for (final tracking in [true, false]) {
    testWidgets(
      'manual product flow from receipt scanner keeps expiryTracking=$tracking',
      (tester) async {
        harness.mockDeviceCamera(tester);
        final catalog = File(featureModuleCatalogAsset).readAsStringSync();
        final modules = FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => tracking || key != 'module_expiry_tracking',
        );
        await pump(tester, modules: modules);

        await tester.tap(find.text('Add product manually'));
        await tester.pumpAndSettle();

        expect(
          find.byType(ExpiriesSection),
          tracking ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('Scan Expiry'),
          tracking ? findsOneWidget : findsNothing,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
}
