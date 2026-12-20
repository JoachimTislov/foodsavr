import 'dart:async';
import 'dart:io';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/error_reporting_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/expiry_capture.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/views/entry_detail_view.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/localized_app.dart';

class _RemoteConfig extends Mock implements FirebaseRemoteConfig {}

class _Auth extends Mock implements IAuthService {}

class _Collections extends Mock implements CollectionService {}

class _ExpiryCapture extends Mock implements ExpiryCapture {}

class _CollectionPreferences extends ChangeNotifier
    implements CollectionPreferencesController {
  @override
  int get expiringSoonDays => 5;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BuildContextFake extends Fake implements BuildContext {}

void main() {
  setUpAll(() async {
    registerFallbackValue(_BuildContextFake());
    registerFallbackValue(DateTime.utc(2026));
    registerFallbackValue(
      RemoteConfigSettings(
        fetchTimeout: Duration.zero,
        minimumFetchInterval: Duration.zero,
      ),
    );
    await setUpLocalizedApp();
  });

  late FakeInventoryApi inventory;
  late _ExpiryCapture capture;
  late _CollectionPreferences preferences;

  setUp(() async {
    await getIt.reset();
    inventory = FakeInventoryApi();
    capture = _ExpiryCapture();
    preferences = _CollectionPreferences();
    final auth = _Auth();
    when(auth.getUserId).thenReturn('user');
    getIt.registerSingleton<InventoryApi>(inventory);
    getIt.registerSingleton<CatalogApi>(FakeCatalogApi());
    getIt.registerSingleton<CollectionService>(_Collections());
    getIt.registerSingleton<IAuthService>(auth);
    getIt.registerSingleton<UserErrors>(
      UserErrors(Logger(level: Level.off), const NoopErrorReporter()),
    );
    getIt.registerSingleton<CollectionPreferencesController>(preferences);
    getIt.registerSingleton<ExpiryCapture>(capture);
  });

  tearDown(() async {
    preferences.dispose();
    await getIt.reset();
  });

  testWidgets('edit expiry opens camera scan option on OCR-capable devices', (
    tester,
  ) async {
    const owner = OwnerId('user');
    final added = await inventory.addEntry(
      owner,
      product: const ProductSnapshot(
        productId: ProductId('milk'),
        name: 'Milk',
      ),
      quantity: 1,
      operationId: const OperationId('seed-1'),
      expiryDate: DateTime.utc(2026, 12, 20),
    );
    final scanned = DateTime.utc(2026, 12, 28);
    when(() => capture.canScanExpiry()).thenAnswer((_) async => true);
    when(() => capture.scanExpiry(any())).thenAnswer((_) async => scanned);

    await pumpLocalized(
      tester,
      EntryDetailView(ownerId: owner, entryId: added.id),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.event_available));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.event), findsOneWidget);
    expect(find.byIcon(Icons.document_scanner_outlined), findsOneWidget);

    await tester.tap(find.byIcon(Icons.document_scanner_outlined));
    await tester.pumpAndSettle();

    final updated = await inventory.getEntry(owner, added.id);
    expect(updated?.expiryDate, scanned);
  });

  testWidgets('clear expiry button is enabled when idle and clears date', (
    tester,
  ) async {
    const owner = OwnerId('user');
    final added = await inventory.addEntry(
      owner,
      product: const ProductSnapshot(
        productId: ProductId('milk'),
        name: 'Milk',
      ),
      quantity: 1,
      operationId: const OperationId('seed-clear'),
      expiryDate: DateTime.utc(2026, 12, 20),
    );

    await pumpLocalized(
      tester,
      EntryDetailView(ownerId: owner, entryId: added.id),
    );
    await tester.pumpAndSettle();

    final clearIcon = find.byIcon(Icons.event_busy);
    expect(clearIcon, findsOneWidget);
    await tester.tap(clearIcon);
    await tester.pumpAndSettle();

    final updated = await inventory.getEntry(owner, added.id);
    expect(updated?.expiryDate, isNull);
  });

  testWidgets('hides expiry editing while expiry tracking is off', (
    tester,
  ) async {
    const owner = OwnerId('user');
    final added = await inventory.addEntry(
      owner,
      product: const ProductSnapshot(
        productId: ProductId('milk'),
        name: 'Milk',
      ),
      quantity: 1,
      operationId: const OperationId('seed-gated'),
      expiryDate: DateTime.utc(2026, 12, 20),
    );
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();

    await pumpLocalized(
      tester,
      FeatureModuleScope(
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => key != 'module_expiry_tracking',
        ),
        child: EntryDetailView(ownerId: owner, entryId: added.id),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Dec 20, 2026'), findsOneWidget);
    expect(find.textContaining('remaining'), findsNothing);
    expect(find.textContaining('Expired'), findsNothing);
    expect(find.text('Today'), findsNothing);
    expect(find.textContaining('days ago'), findsNothing);
    expect(find.byIcon(Icons.event_available), findsNothing);
    expect(find.byIcon(Icons.event_busy), findsNothing);
  });

  testWidgets('never offers product editing from the storage entry', (
    tester,
  ) async {
    const owner = OwnerId('user');
    final added = await inventory.addEntry(
      owner,
      product: const ProductSnapshot(
        productId: ProductId('milk'),
        name: 'Milk',
      ),
      quantity: 1,
      operationId: const OperationId('seed-no-product-edit'),
      expiryDate: DateTime.utc(2026, 12, 20),
    );

    await pumpLocalized(
      tester,
      EntryDetailView(ownerId: owner, entryId: added.id),
    );
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.byTooltip('Edit product'), findsNothing);
    expect(find.byTooltip('Delete this entry'), findsOneWidget);
  });

  testWidgets('inventory off keeps the entry and hides writes', (tester) async {
    const owner = OwnerId('user');
    final added = await inventory.addEntry(
      owner,
      product: const ProductSnapshot(
        productId: ProductId('milk'),
        name: 'Milk',
      ),
      quantity: 1,
      operationId: const OperationId('seed-inventory-off'),
      expiryDate: DateTime.utc(2026, 12, 20),
    );
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();

    await pumpLocalized(
      tester,
      FeatureModuleScope(
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => key != 'module_inventory',
        ),
        child: EntryDetailView(ownerId: owner, entryId: added.id),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Dec 20, 2026'), findsOneWidget);
    expect(find.text('Used'), findsNothing);
    expect(find.text('Thrown away'), findsNothing);
    expect(find.byTooltip('Move to another location'), findsNothing);
    expect(find.byTooltip('Edit product'), findsNothing);
    expect(find.byTooltip('Delete this entry'), findsOneWidget);
  });

  testWidgets(
    'edit expiry writes nothing when tracking turns off while the sheet is open',
    (tester) async {
      const owner = OwnerId('user');
      final original = DateTime.utc(2026, 12, 20);
      final added = await inventory.addEntry(
        owner,
        product: const ProductSnapshot(
          productId: ProductId('milk'),
          name: 'Milk',
        ),
        quantity: 1,
        operationId: const OperationId('seed-edit-live'),
        expiryDate: original,
      );
      final changed = DateTime.utc(2026, 12, 28);
      when(() => capture.canScanExpiry()).thenAnswer((_) async => false);
      when(
        () => capture.pickExpiry(any(), any()),
      ).thenAnswer((_) async => changed);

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
      final modulePreferences = signedInPreferences(
        InMemoryPreferencesRepository(),
      );
      addTearDown(modulePreferences.dispose);
      final resolver = FeatureModuleResolver(
        catalog,
        remote,
        modulePreferences,
      );
      addTearDown(resolver.dispose);
      await remote.start();

      await pumpLocalized(
        tester,
        FeatureModuleResolverScope(
          resolver: resolver,
          child: EntryDetailView(ownerId: owner, entryId: added.id),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.event_available));
      await tester.pumpAndSettle();

      server['module_expiry_tracking'] = false;
      updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.event), findsOneWidget);
      await tester.tap(find.byIcon(Icons.event));
      await tester.pumpAndSettle();

      final updated = await inventory.getEntry(owner, added.id);
      expect(updated?.expiryDate, original);
    },
  );

  testWidgets(
    'move writes nothing when inventory turns off while the dialog is open',
    (tester) async {
      const owner = OwnerId('user');
      final added = await inventory.addEntry(
        owner,
        product: const ProductSnapshot(
          productId: ProductId('milk'),
          name: 'Milk',
        ),
        quantity: 1,
        operationId: const OperationId('seed-move-live'),
        locationId: 'inv-1',
      );
      final collections = getIt<CollectionService>() as _Collections;
      when(() => collections.getCollection('inv-1')).thenAnswer(
        (_) async => const Collection(
          id: 'inv-1',
          name: 'Fridge',
          productIds: [],
          userId: 'user',
        ),
      );
      when(() => collections.getCollection('inv-2')).thenAnswer(
        (_) async => const Collection(
          id: 'inv-2',
          name: 'Pantry',
          productIds: [],
          userId: 'user',
        ),
      );
      when(
        () => collections.getCollectionsForUser(
          'user',
          type: CollectionType.inventory,
        ),
      ).thenAnswer(
        (_) async => const [
          Collection(
            id: 'inv-1',
            name: 'Fridge',
            productIds: [],
            userId: 'user',
          ),
          Collection(
            id: 'inv-2',
            name: 'Pantry',
            productIds: [],
            userId: 'user',
          ),
        ],
      );

      final resolver = liveResolver();
      await pumpLocalized(
        tester,
        FeatureModuleResolverScope(
          resolver: resolver,
          child: EntryDetailView(ownerId: owner, entryId: added.id),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.drive_file_move_outline));
      await tester.pumpAndSettle();
      expect(find.text('Pantry'), findsOneWidget);

      await resolver.setHidden(FeatureModuleIds.inventory, true);
      await tester.pump();

      expect(find.text('Pantry'), findsOneWidget);
      await tester.tap(find.text('Pantry'));
      await tester.pump();

      final updated = await inventory.getEntry(owner, added.id);
      expect(updated?.locationId, 'inv-1');
    },
  );

  testWidgets(
    'use writes nothing when inventory turns off while the quantity sheet is open',
    (tester) async {
      const owner = OwnerId('user');
      final added = await inventory.addEntry(
        owner,
        product: const ProductSnapshot(
          productId: ProductId('milk'),
          name: 'Milk',
        ),
        quantity: 2,
        operationId: const OperationId('seed-use-live'),
      );
      final resolver = liveResolver();
      await pumpLocalized(
        tester,
        FeatureModuleResolverScope(
          resolver: resolver,
          child: EntryDetailView(ownerId: owner, entryId: added.id),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Used'));
      await tester.pumpAndSettle();
      expect(find.text('How many?'), findsOneWidget);

      await resolver.setHidden(FeatureModuleIds.inventory, true);
      await tester.pump();

      expect(find.text('How many?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Used'));
      await tester.pump();

      final updated = await inventory.getEntry(owner, added.id);
      expect(updated?.quantity, 2);
    },
  );

  testWidgets('move location button is enabled when idle and moves entry', (
    tester,
  ) async {
    const owner = OwnerId('user');
    final added = await inventory.addEntry(
      owner,
      product: const ProductSnapshot(
        productId: ProductId('milk'),
        name: 'Milk',
      ),
      quantity: 1,
      operationId: const OperationId('seed-move'),
      locationId: 'inv-1',
    );
    final collections = getIt<CollectionService>() as _Collections;
    when(() => collections.getCollection('inv-1')).thenAnswer(
      (_) async => const Collection(
        id: 'inv-1',
        name: 'Fridge',
        productIds: [],
        userId: 'user',
      ),
    );
    when(() => collections.getCollection('inv-2')).thenAnswer(
      (_) async => const Collection(
        id: 'inv-2',
        name: 'Pantry',
        productIds: [],
        userId: 'user',
      ),
    );
    when(
      () => collections.getCollectionsForUser(
        'user',
        type: CollectionType.inventory,
      ),
    ).thenAnswer(
      (_) async => const [
        Collection(id: 'inv-1', name: 'Fridge', productIds: [], userId: 'user'),
        Collection(id: 'inv-2', name: 'Pantry', productIds: [], userId: 'user'),
      ],
    );

    await pumpLocalized(
      tester,
      EntryDetailView(ownerId: owner, entryId: added.id),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.drive_file_move_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pantry'));
    await tester.pumpAndSettle();

    final updated = await inventory.getEntry(owner, added.id);
    expect(updated?.locationId, 'inv-2');
  });

  testWidgets(
    'deleting a pushed entry detail pops back even when onChanged is set',
    (tester) async {
      const owner = OwnerId('user');
      final added = await inventory.addEntry(
        owner,
        product: const ProductSnapshot(
          productId: ProductId('milk'),
          name: 'Milk',
        ),
        quantity: 1,
        operationId: const OperationId('seed-delete'),
      );
      var onChangedCalled = false;
      bool? reported = true;

      await pumpLocalized(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                Navigator.of(context).push<bool>(
                  MaterialPageRoute<bool>(
                    builder: (_) => EntryDetailView(
                      ownerId: owner,
                      entryId: added.id,
                      onChanged: (changed) {
                        onChangedCalled = true;
                        reported = changed;
                      },
                    ),
                  ),
                );
              },
              child: const Text('Open entry'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open entry'));
      await tester.pumpAndSettle();

      // Pushed route keeps a back button even when onChanged is passed.
      expect(find.byType(BackButton), findsOneWidget);

      await tester.scrollUntilVisible(find.byIcon(Icons.delete), 200);
      await tester.tap(find.byIcon(Icons.delete));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();

      expect(onChangedCalled, isTrue);
      expect(reported, isNull);
      expect(find.text('Open entry'), findsOneWidget);
      expect(await inventory.getEntry(owner, added.id), isNull);
    },
  );
}
