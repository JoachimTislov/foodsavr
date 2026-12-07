import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/multi_scan_controller.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/widgets/product/multi_scan_panel.dart';
import 'package:mocktail/mocktail.dart';

import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);
  testWidgets('repeated frames count once and Done writes once per product', (
    tester,
  ) async {
    final harness = AddProductHarness();
    await harness.register();
    for (final (id, name) in [
      ('7038010000065', 'Milk'),
      ('7038010000072', 'Bread'),
    ]) {
      harness.repository.products.add(
        Product(
          id: id,
          barcode: id,
          name: name,
          userId: 'user',
          description: '',
        ),
      );
    }
    final collections = getIt<CollectionService>();
    when(
      () => collections.addProductsToCollection('inventory', any()),
    ).thenAnswer((_) async {});
    final controller = MultiScanController(
      getIt(),
      collections,
      'user',
      BarcodeScannerService(),
    );
    final scanner = StreamController<(String, int)>(sync: true);
    scanner.stream.listen(
      (event) => controller.accept(
        event.$1,
        'en',
        at: DateTime(2027, 1, 1, 0, 0, event.$2),
      ),
    );
    await pumpLocalized(
      tester,
      Scaffold(
        body: MultiScanPanel(
          controller: controller,
          onDone: () => controller.finish('inventory', (_) async => false),
        ),
      ),
    );
    for (final event in [
      ('7038010000065', 0),
      ('7038010000065', 1),
      ('7038010000072', 1),
      ('7038010000065', 1),
    ]) {
      scanner.add(event);
      await tester.pumpAndSettle();
    }
    expect(controller.batches.map((b) => b.quantity), [2, 1]);
    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Bread'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(harness.repository.updated.map((p) => p.quantity), [2, 1]);
    verify(
      () => collections.addProductsToCollection('inventory', [
        '7038010000065',
        '7038010000072',
      ]),
    ).called(1);
    unawaited(scanner.close());
    await tester.pump();
  });
}
