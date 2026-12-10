import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/batch_expiry_controller.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/open_food_facts_client.dart';
import 'package:foodsavr/services/receipt_barcode_mapping.dart';
import 'package:foodsavr/service_locator.dart';

import '../support/add_product_harness.dart';

/// The controller of [harness], sharing its session receipt-line tracker.
BatchExpiryController controllerOf(AddProductHarness harness) =>
    BatchExpiryController(
      products: getIt(),
      collections: getIt(),
      preferences: getIt(),
      auth: getIt(),
      receiptLines: harness.receiptLines,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'uses normalized barcode across chains before name suggestions',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      const line = Product(
        id: 'line',
        name: 'Receipt milk',
        description: '',
        userId: 'user',
        barcode: '036000291452',
        nonExpiringQuantity: 1,
      );
      harness.repository.products.addAll([
        // Matched in an earlier session of this store's receipt flow: it
        // carries no open line anymore.
        line.copyWith(id: 'closed', barcode: '0036000291452'),
        line.copyWith(id: 'suggestion', barcode: null),
        line,
      ]);
      harness.receiptLines
        ..track(
          productId: 'suggestion',
          lineName: 'Milk',
          units: 1,
          chain: 'Store B',
        )
        ..track(
          productId: 'line',
          lineName: 'Milk',
          units: 1,
          chain: 'Store B',
        );
      final controller = controllerOf(harness);
      addTearDown(controller.dispose);
      await controller.load();

      await controller.handleScan('0036000291452', 'en');

      expect(controller.selected, line);
      expect(controller.receiptBarcode, '0036000291452');
      expect(controller.receiptCandidates, isEmpty);
      expect(harness.openFoodFacts.lookups, isEmpty);
    },
  );

  test(
    'an owned barcode still offers the three closest receipt lines',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      const product = Product(
        id: 'known',
        name: 'Milk',
        description: '',
        userId: 'user',
        barcode: '7038010000065',
      );
      final lines = [
        for (final name in ['Coffee', 'Bread', 'Apple', 'Milk'])
          Product(
            id: name,
            name: name,
            description: '',
            userId: 'user',
            nonExpiringQuantity: 1,
          ),
      ];
      for (final line in lines) {
        harness.receiptLines.track(
          productId: line.id,
          lineName: line.name,
          units: 1,
          chain: 'Store A',
        );
      }
      harness.repository.products.addAll([product, ...lines]);
      final controller = controllerOf(harness);
      addTearDown(controller.dispose);
      await controller.load();

      await controller.handleScan(']Q3010703801000006517271231', 'en');

      expect(controller.selected, product);
      expect(controller.receiptCandidates, hasLength(3));
      expect(controller.receiptCandidates.first, lines.last);
      expect(controller.hasMoreReceiptLines, isTrue);
      expect(controller.openReceiptLines.map((line) => line.id), [
        'Apple',
        'Bread',
        'Coffee',
        'Milk',
      ]);
      expect(harness.openFoodFacts.lookups, isEmpty);
      controller.chooseReceiptLine(lines.last, controller.draftBarcode!);
      expect(controller.date, DateTime(2027, 12, 31));
      await controller.save();

      expect(harness.repository.updated.single.id, lines.last.id);
      expect(harness.receiptLines.openUnitsFor(lines.last.id), 0);
      await controller.handleScan(product.barcode!, 'en');
      expect(
        controller.receiptCandidates.map((line) => line.id),
        isNot(contains('Milk')),
      );
    },
  );

  test(
    'keeps a scanned GS1 date when choosing a suggested receipt line',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      const line = Product(
        id: 'line',
        name: 'Milk',
        description: '',
        userId: 'user',
        nonExpiringQuantity: 1,
      );
      harness.receiptLines.track(
        productId: line.id,
        lineName: 'Milk',
        units: 1,
        chain: 'Store A',
      );
      harness.repository.products.add(line);
      final controller = controllerOf(harness);
      addTearDown(controller.dispose);
      await controller.load();
      await controller.handleScan(']Q3010703801000006517271231', 'en');
      expect(controller.receiptCandidates, [line]);

      controller.chooseReceiptLine(line, '7038010000065');

      expect(controller.date, DateTime(2027, 12, 31));
      expect(controller.canSave, isTrue);
    },
  );

  test('asks which receipt to match when two stores reuse a code', () async {
    final harness = AddProductHarness();
    await harness.register();
    const code = '2098765432101';
    const first = Product(
      id: 'apples',
      name: 'Loose apples',
      description: '',
      userId: 'user',
      barcode: code,
      nonExpiringQuantity: 1,
    );
    const second = Product(
      id: 'pears',
      name: 'Loose pears',
      description: '',
      userId: 'user',
      barcode: code,
      nonExpiringQuantity: 1,
    );
    harness.receiptLines
      ..track(productId: first.id, lineName: 'APL', units: 1, chain: 'Store A')
      ..track(productId: second.id, lineName: 'PR', units: 1, chain: 'Store B');
    harness.repository.products.addAll([first, second]);
    final controller = controllerOf(harness);
    addTearDown(controller.dispose);
    await controller.load();

    await controller.handleScan(code, 'en');

    expect(controller.selected, isNull);
    expect(controller.receiptCandidates, unorderedEquals([first, second]));
    expect(harness.openFoodFacts.lookups, isEmpty);
    controller.chooseReceiptLine(second, controller.draftBarcode!);
    controller.setDate(DateTime(2027, 1, 1));
    await controller.save();

    expect(harness.repository.updated.single.id, second.id);
  });

  test(
    'matches a store code once without external lookup and remembers its chain',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      const line = Product(
        id: 'line',
        name: 'Loose apples',
        description: '',
        userId: 'user',
        nonExpiringQuantity: 3,
      );
      harness.receiptLines.track(
        productId: line.id,
        lineName: 'APL',
        units: 3,
        chain: 'Store A',
      );
      harness.repository.products.add(line);
      final controller = controllerOf(harness);
      await controller.load();
      addTearDown(controller.dispose);
      const code = '2098765432101';
      await controller.handleScan(code, 'en');
      expect(controller.receiptCandidates, [line]);
      expect(harness.openFoodFacts.lookups, isEmpty);
      expect(harness.openFoodFacts.searches, isEmpty);
      await controller.handleScan(
        const OffProductData(barcode: code, name: 'Catalog name'),
        'en',
      );
      expect(controller.draftName, isEmpty);
      controller.chooseReceiptLine(line, code);
      controller.setQuantity(1);
      controller.setDate(DateTime(2027, 1, 1));
      await controller.save();
      expect(harness.repository.updated.single.name, 'Loose apples');
      expect(harness.receiptLines.openUnitsFor(line.id), 2);
      await controller.handleScan(code, 'en');
      expect(controller.quantity, 2);
      controller.setDate(DateTime(2027, 1, 3));
      await controller.save();
      final matched = harness.repository.updated.last;
      expect(matched.expiries.map((e) => e.quantity), [1, 2]);
      expect(harness.receiptLines.openUnitsFor(line.id), 0);
      expect(harness.receiptLines.entryFor(line.id), isNull);
      expect(matched.quantity, 3);
      expect(matched.name, 'Loose apples');
      expect(harness.openFoodFacts.lookups, isEmpty);
      expect(harness.openFoodFacts.searches, isEmpty);
      expect(harness.repository.added, isEmpty);
      final resumed = controllerOf(harness);
      await resumed.load();
      expect(resumed.registered.map((item) => item.quantity), [2, 1]);
      await resumed.completeSession();
      resumed.dispose();
      expect(
        await ReceiptBarcodeMapping().read('user', 'Store A', 'APL'),
        code,
      );
      expect(
        await ReceiptBarcodeMapping().read('user', 'Store B', 'APL'),
        isNull,
      );
    },
  );
}
