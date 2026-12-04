import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/batch_expiry_controller.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/receipt_barcode_mapping.dart';
import 'package:foodsavr/service_locator.dart';

import '../support/add_product_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
        receiptChain: 'Store A',
        receiptLineName: 'APL',
        nonExpiringQuantity: 3,
      );
      harness.repository.products.add(line);
      final controller = BatchExpiryController(
        products: getIt(),
        collections: getIt(),
        preferences: getIt(),
        auth: getIt(),
      );
      await controller.load();
      const code = '2098765432101';
      await controller.handleScan(code, 'en');
      expect(controller.receiptCandidates, [line]);
      expect(harness.openFoodFacts.lookups, isEmpty);
      expect(harness.openFoodFacts.searches, isEmpty);
      controller.chooseReceiptLine(line, code);
      controller.setQuantity(1);
      controller.setDate(DateTime(2027, 1, 1));
      await controller.save();
      expect(harness.repository.updated.single.openReceiptUnits, 2);
      await controller.handleScan(code, 'en');
      expect(controller.quantity, 2);
      controller.setDate(DateTime(2027, 1, 3));
      await controller.save();
      final matched = harness.repository.updated.last;
      expect(matched.expiries.map((e) => e.quantity), [1, 2]);
      expect(matched.receiptMatched, true);
      expect(matched.quantity, 3);
      expect(harness.repository.added, isEmpty);
      final resumed = BatchExpiryController(
        products: getIt(),
        collections: getIt(),
        preferences: getIt(),
        auth: getIt(),
      );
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
