import 'dart:async';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/controllers/multi_scan_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/models/registration_draft.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/scan_stock_service.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/add_product_harness.dart';

class _RemoteConfig extends Mock implements FirebaseRemoteConfig {}

/// A [FakeInventoryApi] whose [addEntry] throws for the given product ids,
/// simulating a per-row write failure.
class _ThrowingInventory extends FakeInventoryApi {
  _ThrowingInventory(this.failFor);

  final Set<String> failFor;

  @override
  Future<InventoryEntry> addEntry(
    OwnerId ownerId, {
    required ProductSnapshot product,
    required int quantity,
    required OperationId operationId,
    DateTime? expiryDate,
    bool estimated = false,
    bool? estimatedFromHistory,
    DateTime? registeredAt,
    String? locationId,
    String? notes,
    List<String> tags = const [],
  }) {
    if (failFor.contains(product.productId.value)) {
      throw StateError(
        'Simulated write failure for ${product.productId.value}',
      );
    }
    return super.addEntry(
      ownerId,
      product: product,
      quantity: quantity,
      operationId: operationId,
      expiryDate: expiryDate,
      estimated: estimated,
      estimatedFromHistory: estimatedFromHistory,
      registeredAt: registeredAt,
      locationId: locationId,
      notes: notes,
      tags: tags,
    );
  }
}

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

    final result = await controller.finish(null, (draft) async {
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
    expect(result.isComplete, isFalse);
    expect(controller.batches.single.saved, isTrue);

    expect(
      (await controller.finish(null, (_) async => false)).isComplete,
      isTrue,
    );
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
    final result = await controller.finish(null, (draft) async {
      reviewed.add(draft.barcode);
      return true;
    });

    expect(result.isComplete, isTrue);
    expect(reviewed, ['2098765432101']);
    // The resolved scan became a dated entry of its registration.
    expect(harness.inventory.stockOf(const ProductId('7038010000737')), 1);
    final entries = await harness.inventory.listEntries(const OwnerId('user'));
    final dated = entries.where((e) => e.expiryDate != null).single;
    expect(dated.estimated, isTrue);
    expect(dated.product.name, 'Tine Helmelk');
  });

  test(
    'an unknown barcode draft carries a human-readable name with scan time',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      final controller = buildController();
      addTearDown(controller.dispose);

      await controller.accept(
        '2098765432101',
        'en',
        at: DateTime(2027, 1, 1, 19, 42),
      );

      RegistrationDraft? captured;
      expect(
        (await controller.finish(null, (draft) async {
          captured = draft;
          return true;
        })).isComplete,
        isTrue,
      );

      expect(captured, isNotNull);
      expect(captured!.name, isNotNull);
      expect(captured!.name!, contains('2098765432101'));
      expect(captured!.name!, contains('19:42'));
    },
  );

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

    expect(
      (await controller.finish(null, (_) async => true)).isComplete,
      isTrue,
    );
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
      registerFallbackValue(
        RemoteConfigSettings(
          fetchTimeout: Duration.zero,
          minimumFetchInterval: Duration.zero,
        ),
      );
      final catalog = bundledCatalog();
      final defaults = catalog.remoteConfigDefaults(production: false);
      final server = {...defaults};
      final updates = StreamController<RemoteConfigUpdate>.broadcast();
      addTearDown(updates.close);
      final remoteConfig = _RemoteConfig();
      when(() => remoteConfig.setDefaults(any())).thenAnswer((_) async {});
      when(() => remoteConfig.ensureInitialized()).thenAnswer((_) async {});
      when(
        () => remoteConfig.setConfigSettings(any()),
      ).thenAnswer((_) async {});
      when(() => remoteConfig.fetchAndActivate()).thenAnswer((_) async => true);
      when(() => remoteConfig.activate()).thenAnswer((_) async => true);
      when(() => remoteConfig.getBool(any())).thenAnswer(
        (invocation) =>
            server[invocation.positionalArguments.single as String]!,
      );
      when(
        () => remoteConfig.onConfigUpdated,
      ).thenAnswer((_) => updates.stream);
      final remote = FeatureModuleRemoteConfig(
        remoteConfig,
        defaults,
        Logger(level: Level.off),
      );
      addTearDown(remote.dispose);
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final modules = FeatureModuleResolver(catalog, remote, preferences);
      addTearDown(modules.dispose);
      await remote.start();
      final controller = MultiScanController(
        getIt<CatalogApi>(),
        getIt<InventoryApi>(),
        getIt<ScanStockService>(),
        'user',
        modules: modules,
      );
      addTearDown(controller.dispose);

      await controller.accept('7038010000737', 'en', at: DateTime(2027));
      expect(controller.batches.single.date, isNotNull);

      server['module_expiry_tracking'] = false;
      updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
      await Future<void>.delayed(Duration.zero);
      expect(modules.isEnabled('expiryTracking'), isFalse);

      expect(
        (await controller.finish(null, (_) async => true)).isComplete,
        isTrue,
      );
      final entries = await harness.inventory.listEntries(
        const OwnerId('user'),
      );
      expect(entries, hasLength(1));
      expect(entries.single.expiryDate, isNull);
    },
  );

  test(
    'finish drops printed dates from an unknown scan after a mid-session kill switch',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      registerFallbackValue(
        RemoteConfigSettings(
          fetchTimeout: Duration.zero,
          minimumFetchInterval: Duration.zero,
        ),
      );
      final catalog = bundledCatalog();
      final defaults = catalog.remoteConfigDefaults(production: false);
      final server = {...defaults};
      final updates = StreamController<RemoteConfigUpdate>.broadcast();
      addTearDown(updates.close);
      final remoteConfig = _RemoteConfig();
      when(() => remoteConfig.setDefaults(any())).thenAnswer((_) async {});
      when(() => remoteConfig.ensureInitialized()).thenAnswer((_) async {});
      when(
        () => remoteConfig.setConfigSettings(any()),
      ).thenAnswer((_) async {});
      when(() => remoteConfig.fetchAndActivate()).thenAnswer((_) async => true);
      when(() => remoteConfig.activate()).thenAnswer((_) async => true);
      when(() => remoteConfig.getBool(any())).thenAnswer(
        (invocation) =>
            server[invocation.positionalArguments.single as String]!,
      );
      when(
        () => remoteConfig.onConfigUpdated,
      ).thenAnswer((_) => updates.stream);
      final remote = FeatureModuleRemoteConfig(
        remoteConfig,
        defaults,
        Logger(level: Level.off),
      );
      addTearDown(remote.dispose);
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final modules = FeatureModuleResolver(catalog, remote, preferences);
      addTearDown(modules.dispose);
      await remote.start();
      final controller = MultiScanController(
        getIt<CatalogApi>(),
        getIt<InventoryApi>(),
        getIt<ScanStockService>(),
        'user',
        modules: modules,
      );
      addTearDown(controller.dispose);

      await controller.accept(
        '2098765432101',
        'en',
        at: DateTime(2027),
        printed: DateTime(2027, 6, 1),
      );
      expect(controller.batches.single.date, DateTime(2027, 6, 1));

      server['module_expiry_tracking'] = false;
      updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
      await Future<void>.delayed(Duration.zero);
      expect(modules.isEnabled('expiryTracking'), isFalse);

      DateTime? drafted;
      var undated = 0;
      expect(
        (await controller.finish(null, (draft) async {
          drafted = draft.batches.firstOrNull?.expiryDate;
          undated = draft.undatedQuantity;
          return true;
        })).isComplete,
        isTrue,
      );
      expect(drafted, isNull);
      expect(undated, 1);
    },
  );

  test(
    'finish writes nothing when inventory turns off after a scan is accepted',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      harness.openFoodFacts.known['7038010000737'] = 'Tine Helmelk';
      final modules = liveResolver();
      final controller = MultiScanController(
        getIt<CatalogApi>(),
        getIt<InventoryApi>(),
        getIt<ScanStockService>(),
        'user',
        modules: modules,
      );
      addTearDown(controller.dispose);

      await controller.accept('7038010000737', 'en', at: DateTime(2027));
      expect(controller.batches, isNotEmpty);

      await modules.setHidden('inventory', true);
      expect(
        (await controller.finish(null, (_) async => true)).isComplete,
        isFalse,
      );
      expect(
        await harness.inventory.listEntries(const OwnerId('user')),
        isEmpty,
      );
    },
  );

  test(
    'one failing row does not abort the remaining rows and is reported',
    () async {
      final harness = AddProductHarness();
      await harness.register();
      harness.openFoodFacts.known['7038010000737'] = 'Tine Helmelk';
      harness.openFoodFacts.known['7038010000744'] = 'Tine Cultura';
      harness.openFoodFacts.known['7038010000751'] = 'Tine Yoghurt';
      final inventory = _ThrowingInventory({'7038010000744'});
      final controller = MultiScanController(
        getIt<CatalogApi>(),
        inventory,
        getIt<ScanStockService>(),
        'user',
      );
      addTearDown(controller.dispose);

      await controller.accept('7038010000737', 'en', at: DateTime(2027));
      await controller.accept('7038010000744', 'en', at: DateTime(2027));
      await controller.accept('7038010000751', 'en', at: DateTime(2027));

      final result = await controller.finish(null, (_) async => true);

      // The failure is reported per row, not as one generic error.
      expect(result.isComplete, isFalse);
      expect(result.savedCount, 2);
      expect(result.totalCount, 3);
      expect(result.failures, hasLength(1));
      expect(result.failures.single.barcode, '7038010000744');

      // The other products were written despite the failure.
      expect(inventory.stockOf(const ProductId('7038010000737')), 1);
      expect(inventory.stockOf(const ProductId('7038010000751')), 1);
      expect(inventory.stockOf(const ProductId('7038010000744')), 0);

      // The saved rows keep their marker; the failed row stays retryable.
      for (final b in controller.batches) {
        if (b.barcode == '7038010000744') {
          expect(b.saved, isFalse);
        } else {
          expect(b.saved, isTrue);
        }
      }
    },
  );
}
