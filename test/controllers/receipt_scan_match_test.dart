import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/batch_expiry_controller.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/services/receipt_barcode_mapping.dart';

import '../support/add_product_harness.dart';

/// The controller of [harness], sharing its session receipt-line tracker.
BatchExpiryController controllerOf(AddProductHarness harness) =>
    BatchExpiryController(
      catalogue: getIt<CatalogueApi>(),
      inventory: getIt<InventoryEntryApi>(),
      preferences: getIt<CollectionPreferencesController>(),
      auth: getIt(),
      receiptLines: harness.receiptLines,
    );

const owner = OwnerId('user');

CatalogueEntry registration(String id, String name, {String? barcode}) =>
    CatalogueEntry(id: id, ownerId: owner, name: name, barcode: barcode);

void seedRegistration(AddProductHarness harness, CatalogueEntry entry) {
  harness.catalogue.personal.putIfAbsent('user', () => {})[entry.id] = entry;
}

Future<void> seedStock(
  AddProductHarness harness,
  CatalogueEntry entry, {
  int quantity = 1,
}) => harness.inventory.addEntry(
  owner,
  product: entry.toSnapshot(),
  quantity: quantity,
  operationId: OperationId('seed-${entry.id}'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'uses normalized barcode across chains before name suggestions',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      final closed = registration(
        'closed',
        'Receipt milk',
        barcode: '0036000291452',
      );
      final suggestion = registration('suggestion', 'Receipt milk');
      final line = registration(
        'line',
        'Receipt milk',
        barcode: '036000291452',
      );
      for (final entry in [closed, suggestion, line]) {
        seedRegistration(harness, entry);
        await seedStock(harness, entry);
      }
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

      expect(controller.selected?.id, line.id);
      expect(controller.receiptBarcode, '0036000291452');
      expect(controller.receiptCandidates, isEmpty);
      expect(harness.openFoodFacts.lookups, isEmpty);
    },
  );

  test('an own barcode still offers the three closest receipt lines', () async {
    final harness = AddProductHarness();
    await harness.register();
    final known = registration('known', 'Milk', barcode: '7038010000065');
    final lines = [
      for (final name in ['Coffee', 'Bread', 'Apple', 'Milk'])
        registration(name, name),
    ];
    seedRegistration(harness, known);
    await seedStock(harness, known);
    for (final line in lines) {
      seedRegistration(harness, line);
      await seedStock(harness, line);
      harness.receiptLines.track(
        productId: line.id,
        lineName: line.name,
        units: 1,
        chain: 'Store A',
      );
    }
    final controller = controllerOf(harness);
    addTearDown(controller.dispose);
    await controller.load();

    await controller.handleScan(']Q3010703801000006517271231', 'en');

    expect(controller.selected?.id, known.id);
    expect(controller.receiptCandidates, hasLength(3));
    expect(controller.receiptCandidates.first.id, lines.last.id);
    expect(controller.hasMoreReceiptLines, isTrue);
    expect(controller.openReceiptLines.map((line) => line.id), [
      'Apple',
      'Bread',
      'Coffee',
      'Milk',
    ]);
    expect(harness.openFoodFacts.lookups, isEmpty);
    controller.chooseReceiptLine(
      harness.catalogue.personal['user']!.values
          .where((entry) => entry.id == lines.last.id)
          .single,
      controller.draftBarcode!,
    );
    expect(controller.date, DateTime(2027, 12, 31));
    await controller.save();

    // The line's undated unit became its dated batch.
    final entries = await harness.inventory.listEntries(owner);
    final milk = entries.where((e) => e.product.productId.value == 'Milk');
    expect(milk.any((e) => e.expiryDate == DateTime.utc(2027, 12, 31)), isTrue);
    expect(
      milk
          .where((e) => e.expiryDate == null)
          .fold(0, (sum, e) => sum + e.quantity),
      0,
    );
    expect(harness.receiptLines.openUnitsFor(lines.last.id), 0);
    await controller.handleScan(known.barcode!, 'en');
    expect(
      controller.receiptCandidates.map((line) => line.id),
      isNot(contains('Milk')),
    );
  });

  test(
    'keeps a scanned GS1 date when choosing a suggested receipt line',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      final line = registration('line', 'Milk');
      seedRegistration(harness, line);
      await seedStock(harness, line);
      harness.receiptLines.track(
        productId: line.id,
        lineName: 'Milk',
        units: 1,
        chain: 'Store A',
      );
      final controller = controllerOf(harness);
      addTearDown(controller.dispose);
      await controller.load();
      await controller.handleScan(']Q3010703801000006517271231', 'en');
      expect(controller.receiptCandidates.map((e) => e.id), [line.id]);

      controller.chooseReceiptLine(
        harness.catalogue.personal['user']!.values
            .where((entry) => entry.id == line.id)
            .single,
        '7038010000065',
      );

      expect(controller.date, DateTime(2027, 12, 31));
      expect(controller.canSave, isTrue);
    },
  );

  test('asks which receipt to match when two stores reuse a code', () async {
    final harness = AddProductHarness();
    await harness.register();
    const code = '2098765432101';
    final first = registration('apples', 'Loose apples', barcode: code);
    final second = registration('pears', 'Loose pears', barcode: code);
    for (final entry in [first, second]) {
      seedRegistration(harness, entry);
      await seedStock(harness, entry);
    }
    harness.receiptLines
      ..track(productId: first.id, lineName: 'APL', units: 1, chain: 'Store A')
      ..track(productId: second.id, lineName: 'PR', units: 1, chain: 'Store B');
    final controller = controllerOf(harness);
    addTearDown(controller.dispose);
    await controller.load();

    await controller.handleScan(code, 'en');

    expect(controller.selected, isNull);
    expect(
      controller.receiptCandidates.map((e) => e.id),
      unorderedEquals([first.id, second.id]),
    );
    expect(harness.openFoodFacts.lookups, isEmpty);
    controller.chooseReceiptLine(
      harness.catalogue.personal['user']!.values
          .where((entry) => entry.id == second.id)
          .single,
      controller.draftBarcode!,
    );
    controller.setDate(DateTime(2027, 1, 1));
    await controller.save();

    final entries = await harness.inventory.listEntries(owner);
    final pears = entries
        .where((e) => e.product.productId.value == second.id)
        .where((e) => e.expiryDate != null)
        .single;
    expect(pears.expiryDate, DateTime.utc(2027, 1, 1));
    expect(harness.receiptLines.openUnitsFor(second.id), 0);
  });

  test(
    'matches a store code once without external lookup and remembers its chain',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      final line = registration('line', 'Loose apples');
      seedRegistration(harness, line);
      await seedStock(harness, line, quantity: 3);
      harness.receiptLines.track(
        productId: line.id,
        lineName: 'APL',
        units: 3,
        chain: 'Store A',
      );
      final controller = controllerOf(harness);
      await controller.load();
      addTearDown(controller.dispose);
      const code = '2098765432101';
      await controller.handleScan(code, 'en');
      expect(controller.receiptCandidates.map((e) => e.id), [line.id]);
      expect(harness.openFoodFacts.lookups, isEmpty);
      expect(harness.openFoodFacts.searches, isEmpty);
      await controller.handleScan(
        const CatalogueEntry(
          id: '',
          ownerId: OwnerId('global'),
          name: 'Catalog name',
          barcode: code,
        ),
        'en',
      );
      expect(controller.draftName, isEmpty);
      controller.chooseReceiptLine(
        harness.catalogue.personal['user']!.values
            .where((entry) => entry.id == line.id)
            .single,
        code,
      );
      controller.setQuantity(1);
      controller.setDate(DateTime(2027, 1, 1));
      await controller.save();
      expect(harness.receiptLines.openUnitsFor(line.id), 2);
      await controller.handleScan(code, 'en');
      expect(controller.quantity, 2);
      controller.setDate(DateTime(2027, 1, 3));
      await controller.save();
      final entries = await harness.inventory.listEntries(owner);
      final apples = entries
          .where((e) => e.product.productId.value == line.id)
          .toList();
      expect(
        apples.any((e) => e.expiryDate == DateTime.utc(2027, 1, 1)),
        isTrue,
      );
      expect(
        apples.any((e) => e.expiryDate == DateTime.utc(2027, 1, 3)),
        isTrue,
      );
      // The line's three units all became dated batches.
      expect(apples.fold(0, (sum, e) => sum + e.quantity), 3);
      expect(harness.receiptLines.openUnitsFor(line.id), 0);
      expect(harness.receiptLines.entryFor(line.id), isNull);
      expect(harness.openFoodFacts.lookups, isEmpty);
      expect(harness.openFoodFacts.searches, isEmpty);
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
