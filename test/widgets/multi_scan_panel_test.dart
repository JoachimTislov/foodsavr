import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/multi_scan_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/scan_stock_service.dart';
import 'package:foodsavr/widgets/product/multi_scan_panel.dart';

import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);
  testWidgets('repeated frames count once and Done writes once per product', (
    tester,
  ) async {
    final harness = AddProductHarness();
    await harness.register();
    const owner = OwnerId('user');
    for (final (id, name) in [
      ('7038010000065', 'Milk'),
      ('7038010000072', 'Bread'),
    ]) {
      harness.catalog.personal.putIfAbsent('user', () => {})[id] = CatalogEntry(
        id: id,
        ownerId: owner,
        name: name,
        barcode: id,
      );
    }
    final controller = MultiScanController(
      getIt<CatalogApi>(),
      getIt<InventoryApi>(),
      getIt<ScanStockService>(),
      'user',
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
    final entries = await harness.inventory.listEntries(owner);
    expect(entries.map((entry) => (entry.product.name, entry.quantity)), [
      ('Bread', 1),
      ('Milk', 2),
    ]);
    expect(entries.every((entry) => entry.locationId == 'inventory'), isTrue);
    unawaited(scanner.close());
    await tester.pump();
  });

  testWidgets(
    'an unresolved row shows the barcode and scan time, not bare digits',
    (tester) async {
      final harness = AddProductHarness();
      await harness.register();
      final controller = MultiScanController(
        getIt<CatalogApi>(),
        getIt<InventoryApi>(),
        getIt<ScanStockService>(),
        'user',
      );
      addTearDown(controller.dispose);

      await controller.accept(
        '2098765432101',
        'en',
        at: DateTime(2027, 1, 1, 19, 42),
      );

      await pumpLocalized(
        tester,
        Scaffold(
          body: MultiScanPanel(controller: controller, onDone: () {}),
        ),
      );
      await tester.pumpAndSettle();

      // The row must not be bare digits; it carries scan-time identity.
      expect(find.text('2098765432101'), findsNothing);
      expect(find.textContaining('2098765432101'), findsOneWidget);
      expect(find.textContaining('19:42'), findsOneWidget);
    },
  );
}
