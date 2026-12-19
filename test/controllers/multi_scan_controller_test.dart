import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/multi_scan_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/scan_stock_service.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/add_product_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  MultiScanController buildController() => MultiScanController(
    getIt<CatalogApi>(),
    getIt<InventoryApi>(),
    getIt<ScanStockService>(),
    'user',
  );

  test('a stationary package counts once across barcode formats', () async {
    final harness = AddProductHarness();
    await harness.register();
    final controller = buildController();
    addTearDown(controller.dispose);

    await controller.accept('036000291452', 'en', at: DateTime(2027));
    await controller.accept('0036000291452', 'en', at: DateTime(2027, 1, 2));

    expect(controller.batches.single.barcode, '0036000291452');
    expect(controller.batches.single.quantity, 1);
  });

  test('retrying Done after a partial form save does not add twice', () async {
    final harness = AddProductHarness();
    await harness.register();
    final controller = buildController();
    addTearDown(controller.dispose);
    await controller.accept('2098765432101', 'en');

    final done = await controller.finish(null, (draft) async {
      // The form registered the barcode under the owner, then failed.
      harness.catalog.personal.putIfAbsent('user', () => {});
      harness.catalog.personal['user']![draft.barcode!] = CatalogEntry(
        id: draft.barcode!,
        ownerId: const OwnerId('user'),
        name: draft.barcode!,
        barcode: draft.barcode,
      );
      return false;
    });
    expect(done, isFalse);
    expect(controller.batches.single.saved, isTrue);

    expect(await controller.finish(null, (_) async => false), isTrue);
    // No stock was ever written for the manual registration.
    expect(harness.inventory.entryById('p_02098765432101'), isNull);
  });

  test('a barcode no registry knows is left for the registration form, '
      'a resolved one is saved without it', () async {
    final harness = AddProductHarness();
    await harness.register();
    harness.openFoodFacts.known['7038010000737'] = 'Tine Helmelk';
    final controller = buildController();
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
    // The resolved scan became a dated entry of its registration.
    expect(harness.inventory.stockOf(const ProductId('7038010000737')), 1);
    final entries = await harness.inventory.listEntries(const OwnerId('user'));
    final dated = entries.where((e) => e.expiryDate != null).single;
    expect(dated.estimated, isTrue);
    expect(dated.product.name, 'Tine Helmelk');
  });

  test('a resolved scan stays undated while expiry tracking is off', () async {
    final harness = AddProductHarness();
    await harness.register();
    harness.openFoodFacts.known['7038010000737'] = 'Tine Helmelk';
    final controller = MultiScanController(
      getIt<CatalogApi>(),
      getIt<InventoryApi>(),
      getIt<ScanStockService>(),
      'user',
      expiryTracking: false,
    );
    addTearDown(controller.dispose);

    await controller.accept('7038010000737', 'en', at: DateTime(2027));

    final known = controller.batches.single;
    expect(known.name, 'Tine Helmelk');
    expect(known.estimated, isFalse);
    expect(known.date, isNull);

    expect(await controller.finish(null, (_) async => true), isTrue);
    final entries = await harness.inventory.listEntries(const OwnerId('user'));
    expect(entries, hasLength(1));
    expect(entries.single.expiryDate, isNull);
  });

  test(
    'finish asks the resolver so a mid-session kill switch leaves scans undated',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      harness.openFoodFacts.known['7038010000737'] = 'Tine Helmelk';
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final modules = bundledResolver(
        preferences,
        off: {'module_expiry_tracking'},
      );
      addTearDown(modules.dispose);
      final controller = MultiScanController(
        getIt<CatalogApi>(),
        getIt<InventoryApi>(),
        getIt<ScanStockService>(),
        'user',
        modules: modules,
      );
      addTearDown(controller.dispose);

      await controller.accept('7038010000737', 'en', at: DateTime(2027));
      expect(controller.batches.single.date, isNull);

      expect(await controller.finish(null, (_) async => true), isTrue);
      final entries = await harness.inventory.listEntries(
        const OwnerId('user'),
      );
      expect(entries, hasLength(1));
      expect(entries.single.expiryDate, isNull);
    },
  );
}
