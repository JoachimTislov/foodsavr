import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/catalogue/testing.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_lookup_queue.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/expiry_scanner_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/scan_stock_service.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/in_memory_preferences_repository.dart';
import 'app_flows.dart';
import 'fake_camera_access.dart';
import 'fake_open_food_facts.dart';
import 'fake_product_repository.dart';

class _Auth extends Mock implements IAuthService {}

class _Collections extends Mock implements CollectionService {}

class _Preferences extends Mock implements CollectionPreferencesController {}

class _ExpiryScanner extends Mock implements ExpiryScannerService {}

/// The catalogue domain's Open Food Facts provider over the scripted
/// [FakeOpenFoodFacts] catalog.
class HarnessOffProvider implements CatalogueLookupProvider {
  HarnessOffProvider(this.facts);

  final FakeOpenFoodFacts facts;

  @override
  String get id => 'openfoodfacts';

  @override
  Future<CatalogueLookupOutcome> lookupBarcode(String barcode) async {
    if (facts.offline) return const CatalogueLookupUnavailable();
    facts.lookups.add(barcode);
    final name = facts.known[barcode];
    if (name == null) return const CatalogueLookupNotFound();
    return CatalogueLookupFound(
      CatalogueEntry(
        id: barcode,
        ownerId: const OwnerId('global'),
        name: name,
        barcode: barcode,
        tags: facts.tags,
        source: id,
      ),
    );
  }

  @override
  Future<CatalogueSearchOutcome> search(String query) async {
    if (facts.offline) return const CatalogueSearchUnavailable();
    facts.searches.add(query);
    if (facts.searchable.isEmpty) return const CatalogueSearchEmpty();
    return CatalogueSearchFound([
      for (final (index, name) in facts.searchable.indexed)
        CatalogueEntry(
          id: '704000000000$index',
          ownerId: const OwnerId('global'),
          name: name,
          barcode: '704000000000$index',
          brand: 'Brand $index',
          tags: facts.tags,
          source: id,
        ),
    ]);
  }
}

/// The services behind the add-product flows, over in-memory fakes.
class AddProductHarness {
  final repository = FakeProductRepository();
  final openFoodFacts = FakeOpenFoodFacts();
  final camera = FakeCameraAccess();
  final preference = CameraPreferenceService();

  /// The owner's catalogue and inventory domains, behind their shared fakes.
  /// Assigned by [register], which wires the catalogue's provider.
  late final FakeCatalogueApi catalogue;
  late final FakeInventoryApi inventory;

  /// The session's open receipt lines (S4): shared by the services
  /// and the controllers the flows construct, so a scan can match a line.
  final receiptLines = SessionReceiptLineTracker();

  /// Calls the camera plugin received.
  final List<String> cameraCalls = [];

  Future<void> register() async {
    await getIt.reset();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    BarcodeScannerService.refreshCameraDetection();

    final auth = _Auth();
    when(auth.getUserId).thenReturn('user');
    when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
    final collections = _Collections();
    when(() => collections.getCollection('inv')).thenAnswer(
      (_) async => const Collection(
        id: 'inv',
        name: 'Fridge',
        productIds: [],
        userId: 'user',
      ),
    );
    when(
      () => collections.addProductToCollection(any(), any()),
    ).thenAnswer((_) async {});
    when(
      () => collections.getCollectionsForUser('user', type: any(named: 'type')),
    ).thenAnswer((_) async => []);
    final preferences = _Preferences();
    when(preferences.resolveDefaultInventoryId).thenAnswer((_) async => null);
    when(
      () => preferences.resolveDefaultInventoryId(userId: 'user'),
    ).thenAnswer((_) async => null);
    when(() => preferences.expiringSoonDays).thenReturn(6);
    final scanner = _ExpiryScanner();
    when(scanner.close).thenAnswer((_) async {});

    final off = HarnessOffProvider(openFoodFacts);
    catalogue = FakeCatalogueApi(registry: CatalogueLookupRegistry([off]));
    inventory = FakeInventoryApi();
    final layoutPreferences = PreferencesController(
      auth,
      InMemoryPreferencesRepository(),
      Logger(level: Level.off),
    );
    addTearDown(layoutPreferences.dispose);

    getIt
      ..registerSingleton<Logger>(Logger(level: Level.off))
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<PreferencesController>(layoutPreferences)
      ..registerSingleton<CollectionPreferencesController>(preferences)
      ..registerSingleton<CameraPreferenceService>(preference)
      ..registerSingleton<CameraPermissionService>(
        CameraPermissionService.withPlatform(preference, camera),
      )
      ..registerSingleton<ExpiryScannerService>(scanner)
      ..registerSingleton<IntakeReceiptLineTracker>(receiptLines)
      ..registerSingleton<ProductService>(
        ProductService(
          repository,
          ProductModelValidator(),
          Logger(level: Level.off),
          receiptLines: receiptLines,
          inventory: inventory,
          entries: inventory,
        ),
      )
      ..registerSingleton<CatalogueApi>(catalogue)
      ..registerSingleton<InventoryApi>(inventory)
      ..registerSingleton<InventoryEntryApi>(inventory)
      ..registerSingleton<OwnedStock>(OwnedStock(inventory))
      ..registerSingleton<ScanStockService>(
        ScanStockService(
          catalogue,
          inventory,
          inventory,
          BarcodeLookupQueue.memory(),
        ),
      );
    registerAppFlows();
  }

  /// Gives the device a back camera that refuses to start, as when the user
  /// denies access, or no camera at all.
  void mockDeviceCamera(WidgetTester tester, {bool present = true}) {
    const channel = MethodChannel('plugins.flutter.io/camera');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      cameraCalls.add(call.method);
      if (call.method == 'dispose') return null;
      if (call.method == 'availableCameras') {
        return [
          if (present)
            {'name': 'back', 'lensFacing': 'back', 'sensorOrientation': 90},
        ];
      }
      throw PlatformException(code: 'CameraAccessDenied');
    });
    BarcodeScannerService.refreshCameraDetection();
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  /// A window tall enough for the whole Add Product form.
  void useTallWindow(WidgetTester tester) {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font is far wider than the real one.
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
  }
}
