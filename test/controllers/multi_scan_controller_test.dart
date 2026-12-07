import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/multi_scan_controller.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/product_service.dart';

import '../support/add_product_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a stationary package counts once across barcode formats', () async {
    final harness = AddProductHarness();
    await harness.register();
    final controller = MultiScanController(
      getIt(),
      getIt(),
      'user',
      BarcodeScannerService(),
    );
    addTearDown(controller.dispose);

    await controller.accept('036000291452', 'en', at: DateTime(2027));
    await controller.accept('0036000291452', 'en', at: DateTime(2027, 1, 2));

    expect(controller.batches.single.barcode, '0036000291452');
    expect(controller.batches.single.quantity, 1);
  });

  test('retrying Done after a partial form save does not add twice', () async {
    final harness = AddProductHarness();
    await harness.register();
    final controller = MultiScanController(
      getIt(),
      getIt(),
      'user',
      BarcodeScannerService(),
    );
    addTearDown(controller.dispose);
    await controller.accept('2098765432101', 'en');

    final done = await controller.finish(null, (draft) async {
      harness.repository.products.add(draft.copyWith(id: 'created'));
      getIt<ProductService>().invalidateCache();
      return false;
    });
    expect(done, isFalse);
    expect(controller.batches.single.saved, isTrue);

    expect(await controller.finish(null, (_) async => false), isTrue);
    expect(harness.repository.updated, isEmpty);
  });

  test('a scan the pipeline does not accept is left for the review form, '
      'an accepted one is saved without it', () async {
    final harness = AddProductHarness();
    await harness.register();
    harness.openFoodFacts.known['7038010000737'] = 'Tine Helmelk';
    final controller = MultiScanController(
      getIt(),
      getIt(),
      'user',
      BarcodeScannerService(),
    );
    addTearDown(controller.dispose);

    await controller.accept('7038010000737', 'en', at: DateTime(2027));
    await controller.accept('2098765432101', 'en', at: DateTime(2027));

    final known = controller.batches.first;
    expect(known.name, 'Tine Helmelk');
    expect(known.estimated, isTrue);
    expect(known.date, isNotNull);
    expect(controller.batches.last.name, isNull);

    final reviewed = <String?>[];
    final done = await controller.finish(null, (draft) async {
      reviewed.add(draft.barcode);
      return true;
    });

    expect(done, isTrue);
    expect(reviewed, ['2098765432101']);
    expect(harness.repository.added.map((p) => p.name), ['Tine Helmelk']);
  });
}
