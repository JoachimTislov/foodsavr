import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/batch_expiry_controller.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';

import '../support/add_product_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AddProductHarness harness;
  late BatchExpiryController controller;
  const milk = Product(
    id: 'milk',
    name: 'Milk',
    description: '',
    userId: 'user',
    barcode: '7038010000065',
    category: 'dairy',
  );
  final scanned = DateTime(2027, 1, 1);

  setUp(() async {
    harness = AddProductHarness();
    await harness.register();
    controller = BatchExpiryController(
      products: getIt(),
      collections: getIt(),
      preferences: getIt(),
      auth: getIt(),
    );
    addTearDown(controller.dispose);
  });

  test(
    'a GS1 scan selects the owned product and saves the printed expiry',
    () async {
      harness.repository.products.add(milk);
      await controller.handleScan(']Q3010703801000006517271231', 'en');
      expect(controller.selected?.id, milk.id);
      await controller.save();
      final entry = harness.repository.updated.single.expiries.single;
      expect(entry.expirationDate, DateTime(2027, 12, 31));
      expect(entry.estimated, isFalse);
      expect(entry.registeredAt, isNotNull);
    },
  );

  test('an undated scan clears the previous product expiry', () async {
    final yogurt = milk.copyWith(id: 'yogurt', barcode: '4006381333931');
    harness.repository.products.addAll([milk, yogurt]);
    await controller.handleScan(']Q3010703801000006517271231', 'en');
    expect(controller.date, DateTime(2027, 12, 31));

    await controller.handleScan(yogurt.barcode!, 'en');

    expect(controller.selected?.id, yogurt.id);
    expect(controller.date, isNull);
    expect(controller.canSave, isFalse);
  });

  test('estimates from a confirmed batch after its stock is used', () async {
    final depleted = milk
        .withExpiry(DateTime(2026, 12, 7), registeredAt: DateTime(2026, 12, 1))
        .takeStock(1)
        .product;
    harness.repository.products.add(Product.fromJson(depleted.toJson()));
    await controller.handleScan(milk.barcode!, 'en');

    expect(controller.estimate(scannedAt: scanned), isTrue);
    expect(controller.estimateBasis, ExpiryEstimateBasis.history);
    expect(controller.date, DateTime(2027, 1, 7));
  });

  for (final history in [true, false]) {
    test(
      'saves scan-time estimate with confirmed history = $history',
      () async {
        final product = milk.copyWith(
          expiries: [
            if (history)
              for (final days in [4, 8])
                ExpiryEntry(
                  quantity: 1,
                  expirationDate: DateTime(2026, 1, 1 + days),
                  registeredAt: DateTime(2026, 1, 1),
                ),
            ExpiryEntry(
              quantity: 1,
              expirationDate: DateTime(2026, 3, 1),
              registeredAt: DateTime(2026, 1, 1),
              estimated: true,
            ),
            ExpiryEntry(quantity: 1, expirationDate: DateTime(2026, 4, 1)),
          ],
        );
        harness.repository.products.add(product);
        controller.select(product);
        expect(controller.estimate(scannedAt: scanned), isTrue);
        expect(
          controller.estimateBasis,
          history ? ExpiryEstimateBasis.history : ExpiryEstimateBasis.typical,
        );
        await controller.save();
        final entry = harness.repository.updated.single.expiries.last;
        expect(entry.expirationDate, DateTime(2027, 1, history ? 7 : 11));
        expect(entry.registeredAt, scanned);
        expect(entry.estimated, isTrue);
      },
    );
  }
}
