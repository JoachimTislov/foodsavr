import 'dart:io';

import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/action_edge.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/shopping_text_item.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/bought_items_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/shelf_life.dart';
import 'package:foodsavr/services/purchase_history_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:foodsavr/views/collection_detail_view.dart';
import 'package:foodsavr/widgets/collection/shopping_list_item_card.dart';
import 'package:foodsavr/widgets/inventory/selectable_item.dart';
import 'package:foodsavr/widgets/inventory/selection_bar.dart';
import 'package:foodsavr/widgets/common/action_dock.dart';
import 'package:foodsavr/widgets/common/quick_actions.dart';
import 'package:foodsavr/widgets/common/empty_state_widget.dart';
import 'package:foodsavr/widgets/product/view_mode_toggle.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../helpers/test_translation_loader.dart';
import '../support/fake_product_repository.dart';
import '../support/app_flows.dart';

class _MockCollectionService extends Mock implements CollectionService {}

class _FakeCollection extends Fake implements Collection {}

class _MockAuthService extends Mock implements IAuthService {}

class _FakePreferences extends ChangeNotifier
    implements CollectionPreferencesController {
  @override
  int get expiringSoonDays => 6;

  @override
  bool moveBoughtImmediately = true;

  @override
  Future<void> setMoveBoughtImmediately(bool value) async {
    moveBoughtImmediately = value;
    notifyListeners();
  }

  String? inventoryId = 'inv-1';

  @override
  Future<String?> resolveDefaultInventoryId({String? userId}) async =>
      inventoryId;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const userId = 'user-1';
  const milk = Product(
    id: 'milk',
    name: 'Milk',
    description: '',
    userId: userId,
  );
  const shoppingList = Collection(
    id: 'shop-1',
    name: 'Weekly Groceries',
    userId: userId,
    type: CollectionType.shoppingList,
    productIds: ['milk'],
  );
  const inventory = Collection(
    id: 'inv-1',
    name: 'Fridge',
    userId: userId,
    type: CollectionType.inventory,
    productIds: [],
  );

  late TestTranslationLoader translations;
  late FakeProductRepository repository;
  late FakeInventoryApi inventoryApi;
  late _MockCollectionService collections;
  late PurchaseHistoryService history;
  late _FakePreferences preferences;
  late List<String> members;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(_FakeCollection());
    translations = TestTranslationLoader();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
  });

  setUp(() async {
    await getIt.reset();
    SharedPreferences.setMockInitialValues({});
    repository = FakeProductRepository([milk]);
    inventoryApi = FakeInventoryApi();
    members = ['milk'];
    collections = _MockCollectionService();
    history = PurchaseHistoryService(Logger(level: Level.off));
    preferences = _FakePreferences();
    when(
      () => collections.getCollection('shop-1'),
    ).thenAnswer((_) async => shoppingList.copyWith(productIds: members));
    when(() => collections.loadContents(any())).thenAnswer(
      (_) async => (
        shoppingList.copyWith(productIds: members),
        repository.products.where((p) => members.contains(p.id)).toList(),
      ),
    );
    when(
      () => collections.getCollectionsForUser(
        userId,
        type: CollectionType.inventory,
      ),
    ).thenAnswer((_) async => [inventory]);
    when(
      () => collections.removeProductFromCollection(
        'shop-1',
        'milk',
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((_) async => members = []);
    when(
      () => collections.moveProduct(
        'shop-1',
        'inv-1',
        'milk',
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((_) async => members = []);
    when(
      () => collections.moveProduct(
        'inv-1',
        'shop-1',
        'milk',
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((_) async => members = ['milk']);
    when(
      () => collections.getInventoriesByProductId(userId, any()),
    ).thenAnswer((_) async => []);
    when(
      () => collections.addProductToCollection('inv-1', 'milk'),
    ).thenAnswer((_) async {});

    final products = ProductService(
      repository,
      ProductModelValidator(),
      Logger(level: Level.off),
      inventory: inventoryApi,
      entries: inventoryApi,
    );
    getIt
      ..registerSingleton<IAuthService>(_MockAuthService())
      ..registerSingleton<InventoryApi>(inventoryApi)
      ..registerSingleton<InventoryEntryApi>(inventoryApi)
      ..registerSingleton<ProductService>(products)
      ..registerSingleton<BoughtItemsService>(
        BoughtItemsService(
          collections,
          products,
          ShelfLifeService(),
          entries: inventoryApi,
        ),
      )
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<CollectionPreferencesController>(preferences)
      ..registerSingleton<PurchaseHistoryService>(history);
    registerAppFlows();
  });

  tearDown(() {
    preferences.dispose();
    return getIt.reset();
  });

  /// Reports [present] as whether the device has a camera.
  void mockCameras(WidgetTester tester, {bool present = true}) {
    const channel = MethodChannel('plugins.flutter.io/camera');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        if (present)
          {'name': 'back', 'lensFacing': 'back', 'sensorOrientation': 90},
      ],
    );
    BarcodeScannerService.refreshCameraDetection();
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      BarcodeScannerService.refreshCameraDetection();
    });
  }

  Future<void> pumpList(
    WidgetTester tester, {
    FeatureModuleRegistry? modules,
    FeatureModuleResolver? resolver,
    Size size = const Size(800, 1000),
    double textScaleFactor = 1,
    bool camera = true,
  }) async {
    const list = CollectionDetailView(collection: shoppingList);
    mockCameras(tester, present: camera);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScaleFactor;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        startLocale: const Locale('en'),
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: translations,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: switch ((modules, resolver)) {
              (final modules?, _) => FeatureModuleScope(
                modules: modules,
                child: list,
              ),
              (_, final resolver?) => FeatureModuleResolverScope(
                resolver: resolver,
                child: list,
              ),
              _ => list,
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> move(WidgetTester tester) async {
    await tester.longPress(find.text('Milk').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fridge'));
    await tester.pumpAndSettle();
  }

  testWidgets('shopping lists offer no view mode toggle', (tester) async {
    await pumpList(tester);

    expect(find.byType(ViewModeToggle), findsNothing);
  });

  for (final scanning in [true, false]) {
    testWidgets('the receipt scan button is offered = $scanning', (
      tester,
    ) async {
      final catalog = File(featureModuleCatalogAsset).readAsStringSync();
      await pumpList(
        tester,
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => scanning || key != 'module_receipt_scan',
        ),
      );

      expect(
        find.widgetWithText(FilledButton, 'Scan receipt'),
        scanning ? findsOneWidget : findsNothing,
      );
      expect(find.text('Quick import'), findsOneWidget);
    });
  }

  testWidgets('without a camera the receipt scan button is hidden', (
    tester,
  ) async {
    await pumpList(tester, camera: false);

    expect(find.widgetWithText(FilledButton, 'Scan receipt'), findsNothing);
    expect(find.text('Quick import'), findsOneWidget);
  });

  testWidgets('hiding receipt scanning removes the receipt scan button', (
    tester,
  ) async {
    final resolver = liveResolver();
    await pumpList(tester, resolver: resolver);
    final scan = find.widgetWithText(FilledButton, 'Scan receipt');
    expect(scan, findsOneWidget);

    await resolver.setHidden(FeatureModuleIds.receiptScan, true);
    await tester.pumpAndSettle();

    expect(scan, findsNothing);
    expect(find.text('Quick import'), findsOneWidget);
  });

  testWidgets('an empty list without history renders the compact form', (
    tester,
  ) async {
    members = [];
    await pumpList(tester);

    expect(find.byType(EmptyStateWidget), findsNothing);
    expect(find.text('Purchase history'), findsNothing);
    expect(find.text('No products'), findsOneWidget);
  });

  testWidgets('a bought item is recorded once with readable history', (
    tester,
  ) async {
    await inventoryApi.addEntry(
      const OwnerId(userId),
      product: milk.snapshot,
      quantity: 1,
      operationId: const OperationId('milk'),
    );
    getIt.registerSingleton<OwnedStock>(OwnedStock(inventoryApi));
    await pumpList(tester);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    expect(await history.load(userId), hasLength(1));
    expect(find.byType(Checkbox), findsNothing);
    expect(find.textContaining('1 · Added by hand · '), findsOneWidget);
    expect(find.textContaining('manual'), findsNothing);
  });

  testWidgets('manual check-off undo restores the item and clears history', (
    tester,
  ) async {
    await inventoryApi.addEntry(
      const OwnerId(userId),
      product: milk.snapshot,
      quantity: 4,
      operationId: const OperationId('fridge-milk'),
      locationId: 'inv-1',
    );
    await inventoryApi.addEntry(
      const OwnerId(userId),
      product: milk.snapshot,
      quantity: 1,
      operationId: const OperationId('list-milk'),
      locationId: 'shop-1',
    );
    getIt.registerSingleton<OwnedStock>(OwnedStock(inventoryApi));
    await pumpList(tester);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    expect(await history.load(userId), hasLength(1));
    expect(find.byType(Checkbox), findsNothing);
    expect(find.text('Undo'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(await history.load(userId), isEmpty);
    expect(find.byType(Checkbox), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    final entries = await inventoryApi.listEntries(const OwnerId(userId));
    expect(
      entries.singleWhere((entry) => entry.locationId == 'inv-1').quantity,
      4,
    );
    expect(
      entries.singleWhere((entry) => entry.locationId == 'shop-1').quantity,
      1,
    );
  });

  testWidgets('unchecking a ticked item leaves purchase history empty', (
    tester,
  ) async {
    preferences.moveBoughtImmediately = false;
    await pumpList(tester);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    expect(await history.load(userId), isEmpty);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    expect(await history.load(userId), isEmpty);
  });

  testWidgets('receipt purchases show no undo from the list', (tester) async {
    await history.record(
      userId,
      [milk],
      PurchaseSource.receipt,
      quantities: const {'milk': 1},
    );
    await pumpList(tester);

    expect(find.textContaining('Receipt'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
    expect(find.byType(Checkbox), findsOneWidget);
  });

  testWidgets('a removal rejected later withdraws the purchase', (
    tester,
  ) async {
    void Function()? reject;
    when(
      () => collections.moveProduct(
        'shop-1',
        'inv-1',
        'milk',
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((invocation) async {
      reject = invocation.namedArguments[#onRejected] as void Function()?;
      members = [];
    });
    await pumpList(tester);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(await history.load(userId), hasLength(1));

    // Firestore rolls the removal back before reporting the rejection.
    members = ['milk'];
    reject!();
    await tester.pumpAndSettle();

    expect(await history.load(userId), isEmpty);
    expect(await history.loadAllPendingRemovals(), isEmpty);
    expect(find.byType(Checkbox), findsOneWidget);
    expect(find.textContaining('Added by hand'), findsNothing);
  });

  testWidgets('a failed removal records no purchase', (tester) async {
    when(
      () => collections.moveProduct(
        'shop-1',
        'inv-1',
        'milk',
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((_) async => throw StateError('rejected'));
    await pumpList(tester);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    expect(await history.load(userId), isEmpty);
    expect(find.byType(Checkbox), findsOneWidget);
  });

  testWidgets('quantity controls wait for the pending change', (tester) async {
    final removal = Completer<void>();
    when(
      () => collections.moveProduct(
        'shop-1',
        'inv-1',
        'milk',
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((_) => removal.future);
    await pumpList(tester);

    await tester.tap(find.byType(Checkbox));
    await tester.pump();

    expect(tester.widget<Checkbox>(find.byType(Checkbox)).onChanged, isNull);
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.delete_outline).last,
          )
          .onPressed,
      isNull,
    );

    members = [];
    removal.complete();
    await tester.pumpAndSettle();
  });

  testWidgets(
    'checked products move with expiry on Done; text entries stay ticked',
    (tester) async {
      preferences.moveBoughtImmediately = false;
      repository.products[0] = milk.copyWith(category: 'dairy');
      var textItems = {'text_1': const ShoppingTextItem(name: 'Cheese')};
      final stocked = <String>[];
      when(() => collections.loadContents(any())).thenAnswer(
        (_) async => (
          shoppingList.copyWith(productIds: members, textItems: textItems),
          repository.products.where((p) => members.contains(p.id)).toList(),
        ),
      );
      when(
        () => collections.moveProduct(
          'shop-1',
          'inv-1',
          'milk',
          onRejected: any(named: 'onRejected'),
        ),
      ).thenAnswer((_) async {
        members = [];
        stocked.add('milk');
      });
      // The product path moves existing entries; seed one on the list.
      await inventoryApi.addEntry(
        const OwnerId(userId),
        product: milk.snapshot,
        quantity: 1,
        operationId: const OperationId('seed-milk'),
        locationId: 'shop-1',
      );
      await pumpList(tester);
      expect(find.text('Done shopping'), findsNothing);

      await tester.tap(find.byType(Checkbox).first);
      await tester.tap(find.byType(Checkbox).last);
      await tester.pumpAndSettle();
      // Checked items stay until Done, also after leaving the list.
      expect(find.byType(Checkbox), findsNWidgets(2));
      expect(await history.loadChecked('shop-1'), {'milk', 'text_1'});
      expect(stocked, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await pumpList(tester);
      expect(
        tester.widgetList<Checkbox>(find.byType(Checkbox)).map((b) => b.value),
        [true, true],
      );

      await tester.tap(find.text('Done shopping'));
      await tester.pumpAndSettle();

      // Only the product moved; the free-text entry stays, still ticked.
      expect(find.byType(Checkbox), findsOneWidget);
      expect(stocked, ['milk']);
      for (final product in repository.products) {
        expect(product.toJson().containsKey('expiries'), isFalse);
      }
      final placed = await inventoryApi.listEntries(const OwnerId(userId));
      expect(placed, isNotEmpty);
      expect(await history.loadChecked('shop-1'), {'text_1'});
    },
  );

  testWidgets('Done moves only checked items and keeps a failed one', (
    tester,
  ) async {
    preferences.moveBoughtImmediately = false;
    repository.products.add(milk.copyWith(id: 'eggs', name: 'Eggs'));
    repository.products.add(milk.copyWith(id: 'tea', name: 'Tea'));
    members = ['milk', 'eggs', 'tea'];
    when(
      () => collections.moveProduct(
        'shop-1',
        'inv-1',
        any(),
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((invocation) async {
      final id = invocation.positionalArguments[2] as String;
      if (id == 'milk') throw StateError('rejected');
      members = [...members]..remove(id);
    });
    await pumpList(tester);

    await tester.tap(find.byType(Checkbox).at(0));
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done shopping'));
    await tester.pumpAndSettle();

    expect(members, ['milk', 'tea']);
    expect(await history.loadChecked('shop-1'), {'milk'});
    expect(await history.load(userId), hasLength(1));
    expect(find.textContaining('1 of 2 moved'), findsOneWidget);
    expect(find.textContaining('Still on the list: Milk'), findsOneWidget);
  });

  testWidgets('select mode paints one checkbox per row, not two', (
    tester,
  ) async {
    repository.products.add(milk.copyWith(id: 'eggs', name: 'Eggs'));
    members = ['milk', 'eggs'];
    await pumpList(tester);

    // Normal mode: one bought-toggle checkbox per row, no selection bar.
    expect(find.byType(Checkbox), findsNWidgets(2));
    expect(find.byType(SelectableItem), findsNothing);
    expect(find.byType(SelectionBar), findsNothing);

    // The action-dock select badge enters selection mode.
    await tester.tap(find.widgetWithText(FilledButton, 'Select'));
    await tester.pumpAndSettle();

    // Select mode wraps each row in SelectableItem, which paints its own
    // checkbox. The card's bought toggle is hidden, so still one per row.
    expect(find.byType(SelectionBar), findsOneWidget);
    expect(find.byType(SelectableItem), findsNWidgets(2));
    expect(find.byType(Checkbox), findsNWidgets(2));

    // Tapping the badge again returns to normal mode.
    await tester.tap(find.widgetWithText(FilledButton, 'Select'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionBar), findsNothing);
    expect(find.byType(SelectableItem), findsNothing);
    expect(find.byType(Checkbox), findsNWidgets(2));
  });

  testWidgets('the dock select badge toggles selection mode and rows select', (
    tester,
  ) async {
    await pumpList(tester);

    final badge = find.widgetWithText(FilledButton, 'Select');
    expect(badge, findsOneWidget);
    expect(find.byType(SelectionBar), findsNothing);

    await tester.tap(badge);
    await tester.pumpAndSettle();
    expect(find.byType(SelectionBar), findsOneWidget);
    expect(find.text('0 selected'), findsOneWidget);

    // A row tap now selects instead of navigating.
    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    // Exiting through the selection bar returns to normal mode.
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionBar), findsNothing);
    expect(find.byType(SelectableItem), findsNothing);
  });

  testWidgets('rows expose no Select quick action anymore', (tester) async {
    await pumpList(tester);

    await tester.longPress(find.text('Milk').first);
    await tester.pumpAndSettle();

    // The row menu holds only the item actions; the dock badge above the
    // list is the single Select entry point.
    expect(find.byType(PopupMenuItem<QuickAction>), findsNWidgets(4));
    expect(
      find.widgetWithText(PopupMenuItem<QuickAction>, 'Edit Product'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(PopupMenuItem<QuickAction>, 'Move'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(PopupMenuItem<QuickAction>, 'Duplicate'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(PopupMenuItem<QuickAction>, 'Delete'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(PopupMenuItem<QuickAction>, 'Select'),
      findsNothing,
    );
  });

  for (final edge in ActionEdge.values) {
    testWidgets('the action dock with the select badge docks ${edge.name}', (
      tester,
    ) async {
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      await preferences.setActionEdge(edge);
      getIt.registerSingleton<PreferencesController>(preferences);
      await pumpList(tester);

      final wrap = tester.widget<Wrap>(
        find.descendant(
          of: find.byType(ActionDock),
          matching: find.byType(Wrap),
        ),
      );
      expect(
        wrap.alignment,
        edge == ActionEdge.leading ? WrapAlignment.start : WrapAlignment.end,
      );
      expect(find.widgetWithText(FilledButton, 'Select'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Select'));
      await tester.pumpAndSettle();
      expect(find.byType(SelectionBar), findsOneWidget);
    });
  }

  testWidgets('the dock wraps without overflow at 320px and 2x text', (
    tester,
  ) async {
    await pumpList(tester, size: const Size(320, 800), textScaleFactor: 2);

    expect(tester.takeException(), isNull);
    expect(find.widgetWithText(FilledButton, 'Select'), findsOneWidget);
    expect(find.text('Quick import'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Select'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(SelectionBar), findsOneWidget);
  });

  testWidgets(
    'Done skips text entries and reports a per-item failure by name',
    (tester) async {
      preferences.moveBoughtImmediately = false;
      repository.products.add(milk.copyWith(id: 'eggs', name: 'Eggs'));
      members = ['milk', 'eggs'];
      final textItems = {'text_1': const ShoppingTextItem(name: 'Cheese')};
      when(() => collections.loadContents(any())).thenAnswer(
        (_) async => (
          shoppingList.copyWith(productIds: members, textItems: textItems),
          repository.products.where((p) => members.contains(p.id)).toList(),
        ),
      );
      when(
        () => collections.moveProduct(
          'shop-1',
          'inv-1',
          any(),
          onRejected: any(named: 'onRejected'),
        ),
      ).thenAnswer((invocation) async {
        final id = invocation.positionalArguments[2] as String;
        if (id == 'milk') throw StateError('rejected');
        members = [...members]..remove(id);
      });
      for (final product in repository.products) {
        await inventoryApi.addEntry(
          const OwnerId(userId),
          product: product.snapshot,
          quantity: 1,
          operationId: OperationId('seed-${product.id}'),
          locationId: 'shop-1',
        );
      }
      await pumpList(tester);

      // Tick all three rows: two products and the free-text entry.
      await tester.tap(find.byType(Checkbox).at(0));
      await tester.tap(find.byType(Checkbox).at(1));
      await tester.tap(find.byType(Checkbox).at(2));
      await tester.pumpAndSettle();
      expect(await history.loadChecked('shop-1'), {'milk', 'eggs', 'text_1'});

      await tester.tap(find.text('Done shopping'));
      await tester.pumpAndSettle();

      // The text entry was never sent to inventory.
      verifyNever(
        () => collections.stockTextItem(
          any(),
          any(),
          any(),
          any(),
          onRejected: any(named: 'onRejected'),
        ),
      );
      // Eggs moved; milk failed and stays ticked; Cheese stays ticked too.
      expect(members, ['milk']);
      expect(await history.loadChecked('shop-1'), {'milk', 'text_1'});
      expect(await history.load(userId), hasLength(1));
      // The failure is reported with the item's name, not swallowed.
      expect(find.textContaining('1 of 2 moved'), findsOneWidget);
      expect(find.textContaining('Still on the list: Milk'), findsOneWidget);
    },
  );

  testWidgets('unticking never moves an item', (tester) async {
    await history.saveChecked('shop-1', {'milk'});
    await pumpList(tester);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    expect(members, ['milk']);
    expect(await history.loadChecked('shop-1'), isEmpty);
  });

  testWidgets('the switch changes when items move', (tester) async {
    await pumpList(tester);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    expect(preferences.moveBoughtImmediately, isFalse);
  });

  testWidgets('without an inventory the items stay on the list', (
    tester,
  ) async {
    preferences.inventoryId = null;
    await pumpList(tester);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    expect(find.textContaining('Create an inventory first'), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
    expect(await history.load(userId), isEmpty);
  });

  testWidgets('swiping removes an item and Undo restores it', (tester) async {
    when(
      () => collections.addProductToCollection('shop-1', 'milk'),
    ).thenAnswer((_) async => members = ['milk']);
    await history.saveChecked('shop-1', {'milk'});
    await pumpList(tester);

    await tester.drag(find.byType(ShoppingListItemCard), const Offset(-700, 0));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsNothing);
    expect(await history.load(userId), isEmpty);

    expect(await history.loadChecked('shop-1'), isEmpty);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsOneWidget);
  });

  testWidgets('quantity changes apply to the stored product', (tester) async {
    await inventoryApi.addEntry(
      const OwnerId(userId),
      product: milk.snapshot,
      quantity: 5,
      operationId: const OperationId('seed'),
    );
    await pumpList(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(ShoppingListItemCard),
        matching: find.widgetWithIcon(IconButton, Icons.add),
      ),
    );
    await tester.pumpAndSettle();

    final units = (await inventoryApi.listEntries(
      const OwnerId(userId),
    )).fold(0, (sum, entry) => sum + entry.quantity);
    expect(units, 6);
  });

  testWidgets('a failed move keeps the item and is reported', (tester) async {
    when(
      () => collections.moveProduct(
        'shop-1',
        'inv-1',
        'milk',
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((_) async => throw StateError('rejected'));
    await pumpList(tester);

    await move(tester);

    expect(find.text('Could not move the product. Try again.'), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
  });

  testWidgets('a move rejected later is reported and reloaded', (tester) async {
    void Function()? reject;
    when(
      () => collections.moveProduct(
        'shop-1',
        'inv-1',
        'milk',
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((invocation) async {
      reject = invocation.namedArguments[#onRejected] as void Function()?;
      members = [];
    });
    await pumpList(tester);
    await move(tester);
    expect(find.byType(Checkbox), findsNothing);

    members = ['milk'];
    reject!();
    await tester.pumpAndSettle();

    expect(find.text('Could not move the product. Try again.'), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
  });

  testWidgets('a failed duplicate leaves no stray copy', (tester) async {
    when(
      () => collections.addProductToCollection('inv-1', any()),
    ).thenAnswer((_) async => throw StateError('rejected'));
    await pumpList(tester);

    await tester.longPress(find.text('Milk').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate'));
    await tester.pumpAndSettle();

    final catalog = getIt<CatalogApi>() as FakeCatalogApi;
    expect(catalog.deleted, hasLength(1));
    expect(await catalog.listPersonal(const OwnerId(userId)), isEmpty);
    expect(
      (await inventoryApi.listEntries(
        const OwnerId(userId),
      )).where((entry) => entry.locationId == 'inv-1'),
      isEmpty,
    );
    expect(repository.added, isEmpty);
    expect(repository.products.map((p) => p.id), ['milk']);
    expect(find.textContaining('Could not duplicate'), findsOneWidget);
  });

  testWidgets('re-adding a deleted product offers to create it again', (
    tester,
  ) async {
    await history.record(
      userId,
      [milk.copyWith(id: 'gone', name: 'Eggs')],
      PurchaseSource.manual,
      quantities: {'gone': 6},
    );
    when(() => collections.addProductToCollection('shop-1', any())).thenAnswer((
      invocation,
    ) async {
      members = [...members, invocation.positionalArguments[1] as String];
    });
    await pumpList(tester);

    await tester.tap(find.text('Re-add'));
    await tester.pumpAndSettle();
    expect(find.text('Create Eggs again with quantity 6?'), findsOneWidget);
    expect(repository.added, isEmpty);
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    final catalog = getIt<CatalogApi>() as FakeCatalogApi;
    final created = (await catalog.listPersonal(const OwnerId(userId))).single;
    expect(created.name, 'Eggs');
    expect(repository.added, isEmpty);
    expect(members, ['milk', created.id]);
  });

  for (final menu in ['long-press', 'right-click']) {
    testWidgets('a failed delete from the $menu menu is reported', (
      tester,
    ) async {
      repository.deleteError = StateError('rejected');
      await pumpList(tester);

      if (menu == 'right-click') {
        await tester.tap(find.text('Milk').first, buttons: kSecondaryButton);
      } else {
        await tester.longPress(find.text('Milk').first);
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(
        tester.widget<Checkbox>(find.byType(Checkbox)).onChanged,
        isNotNull,
      );
    });
  }

  testWidgets('a checked free-text item is removed and can be re-added', (
    tester,
  ) async {
    var textItems = {
      'text_1': const ShoppingTextItem(name: 'Birthday candles'),
    };
    members = [];
    when(() => collections.loadContents(any())).thenAnswer(
      (_) async => (
        shoppingList.copyWith(productIds: [], textItems: textItems),
        <Product>[],
      ),
    );
    when(
      () => collections.removeTextItem(
        'shop-1',
        'text_1',
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((_) async => textItems = {});
    when(
      () => collections.addProductToCollection('inv-1', any()),
    ).thenAnswer((_) async {});
    when(
      () => collections.stockTextItem(
        'shop-1',
        'text_1',
        'inv-1',
        any(),
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer((_) async => textItems = {});
    when(
      () => collections.addTextItems('shop-1', any()),
    ).thenAnswer((_) async {});
    await pumpList(tester);

    // A free-text item has no product to move or duplicate.
    await tester.longPress(find.text('Birthday candles'));
    await tester.pumpAndSettle();
    expect(find.text('Move'), findsNothing);
    expect(find.text('Duplicate'), findsNothing);
    expect(find.text('Edit Product'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    expect(find.byType(Checkbox), findsNothing);
    expect(await history.load(userId), hasLength(1));

    await tester.tap(find.text('Re-add'));
    await tester.pumpAndSettle();

    verify(
      () => collections.addTextItems('shop-1', [
        (name: 'Birthday candles', quantity: 1),
      ]),
    ).called(1);
    // Buying it made one inventory product.
    expect(repository.added.single.name, 'Birthday candles');
  });

  testWidgets('counting down to zero removes the item and can be undone', (
    tester,
  ) async {
    when(
      () => collections.addProductToCollection('shop-1', 'milk'),
    ).thenAnswer((_) async => members = ['milk']);
    await pumpList(tester);

    await tester.tap(find.byTooltip('Remove from list'));
    await tester.pumpAndSettle();

    expect(find.byType(Checkbox), findsNothing);
    // It was not bought, and the product itself is kept.
    expect(await history.load(userId), isEmpty);
    expect(repository.products, hasLength(1));

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(find.byType(Checkbox), findsOneWidget);
  });

  testWidgets('typing in the add field saves free-text items', (tester) async {
    when(
      () => collections.addTextItems('shop-1', any()),
    ).thenAnswer((_) async {});
    await pumpList(tester);
    final field = find.widgetWithText(TextField, 'Add item, e.g. 2x milk');

    await tester.enterText(field, '2x Candles');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    verify(
      () =>
          collections.addTextItems('shop-1', [(name: 'Candles', quantity: 2)]),
    ).called(1);
    expect(find.text('2x Candles'), findsNothing);
    expect(repository.added, isEmpty);
  });

  testWidgets('a pushed list on a phone has a back button and section name', (
    tester,
  ) async {
    await pumpList(tester);
    // The only route of the app has nothing to go back to.
    expect(find.byTooltip('Back'), findsNothing);
    tester.view.physicalSize = const Size(390, 900);
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  const CollectionDetailView(collection: shoppingList),
            ),
          ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Shopping List'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Back'), findsNothing);
  });

  testWidgets('quantity changes apply to a personal catalog product', (
    tester,
  ) async {
    final catalog = getIt<CatalogApi>() as FakeCatalogApi;
    final honey = await catalog.savePersonal(
      const CatalogEntry(
        id: 'cat-honey',
        ownerId: OwnerId(userId),
        name: 'Wild Honey',
        category: 'pantry',
      ),
    );
    await inventoryApi.addEntry(
      const OwnerId(userId),
      product: honey.toSnapshot(),
      quantity: 2,
      operationId: const OperationId('seed-honey'),
      locationId: 'shop-1',
    );
    members = [honey.id];
    const honeyProduct = Product(
      id: 'cat-honey',
      name: 'Wild Honey',
      description: '',
      userId: userId,
      category: 'pantry',
    );
    when(() => collections.loadContents(any())).thenAnswer(
      (_) async => (
        shoppingList.copyWith(productIds: members),
        members.contains(honey.id) ? [honeyProduct] : <Product>[],
      ),
    );

    await pumpList(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(ShoppingListItemCard),
        matching: find.widgetWithIcon(IconButton, Icons.add),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Could not save the product. Try again.'), findsNothing);
    final units = (await inventoryApi.listEntries(
      const OwnerId(userId),
    )).fold(0, (sum, entry) => sum + entry.quantity);
    expect(units, 3);
  });

  testWidgets(
    're-adding a personal catalog product reuses the catalog entry without recreate dialog',
    (tester) async {
      final catalog = getIt<CatalogApi>() as FakeCatalogApi;
      final honey = await catalog.savePersonal(
        const CatalogEntry(
          id: 'cat-honey',
          ownerId: OwnerId(userId),
          name: 'Wild Honey',
          category: 'pantry',
        ),
      );
      const honeyProduct = Product(
        id: 'cat-honey',
        name: 'Wild Honey',
        description: '',
        userId: userId,
        category: 'pantry',
      );
      members = [];
      when(() => collections.loadContents(any())).thenAnswer(
        (_) async => (
          shoppingList.copyWith(productIds: members),
          members.contains(honey.id) ? [honeyProduct] : <Product>[],
        ),
      );
      when(
        () => collections.addProductToCollection('shop-1', honey.id),
      ).thenAnswer((_) async => members = [honey.id]);

      await history.record(
        userId,
        [honeyProduct],
        PurchaseSource.manual,
        quantities: {honey.id: 3},
      );

      await pumpList(tester);

      await tester.tap(find.text('Re-add'));
      await tester.pumpAndSettle();

      expect(
        find.text('Create Wild Honey again with quantity 3?'),
        findsNothing,
      );
      verify(
        () => collections.addProductToCollection('shop-1', honey.id),
      ).called(1);
      final units = (await inventoryApi.listEntries(
        const OwnerId(userId),
      )).fold(0, (sum, entry) => sum + entry.quantity);
      expect(units, 3);
    },
  );

  testWidgets(
    'delete icon removes a stored product and its list-owned stock, and Undo restores both',
    (tester) async {
      const eggs = Product(
        id: 'eggs',
        name: 'Eggs',
        description: '',
        userId: userId,
      );
      repository.products.add(eggs);
      await inventoryApi.addEntry(
        const OwnerId(userId),
        product: milk.snapshot,
        quantity: 1,
        operationId: const OperationId('list-milk'),
        locationId: 'shop-1',
      );
      await inventoryApi.addEntry(
        const OwnerId(userId),
        product: eggs.snapshot,
        quantity: 2,
        operationId: const OperationId('fridge-eggs'),
        locationId: 'inv-1',
      );
      getIt.registerSingleton<OwnedStock>(OwnedStock(inventoryApi));
      when(
        () => collections.addProductToCollection('shop-1', 'milk'),
      ).thenAnswer((_) async => members = ['milk']);
      await pumpList(tester);

      expect(find.text('Milk'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove from list'));
      await tester.pumpAndSettle();

      expect(find.text('Milk'), findsNothing);
      expect(members, isEmpty);
      var entries = await inventoryApi.listEntries(const OwnerId(userId));
      expect(entries.where((entry) => entry.locationId == 'shop-1'), isEmpty);
      expect(
        entries
            .where((entry) => entry.product.productId.value == 'eggs')
            .single
            .quantity,
        2,
      );
      expect(
        repository.products.where((product) => product.id == 'milk'),
        isNotEmpty,
      );

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(find.text('Milk'), findsOneWidget);
      expect(members, ['milk']);
      entries = await inventoryApi.listEntries(const OwnerId(userId));
      expect(
        entries.where((entry) => entry.locationId == 'shop-1').single.quantity,
        1,
      );
      expect(
        entries
            .where((entry) => entry.product.productId.value == 'eggs')
            .single
            .quantity,
        2,
      );

      await tester.tap(find.byTooltip('Remove from list'));
      await tester.pumpAndSettle();
      await pumpList(tester);
      expect(find.text('Milk'), findsNothing);
      entries = await inventoryApi.listEntries(const OwnerId(userId));
      expect(entries.where((entry) => entry.locationId == 'shop-1'), isEmpty);
    },
  );

  testWidgets('quantity above one still decrements instead of removing', (
    tester,
  ) async {
    await inventoryApi.addEntry(
      const OwnerId(userId),
      product: milk.snapshot,
      quantity: 2,
      operationId: const OperationId('list-milk-2'),
      locationId: 'shop-1',
    );
    getIt.registerSingleton<OwnedStock>(OwnedStock(inventoryApi));
    await pumpList(tester);

    expect(find.byTooltip('Remove from list'), findsNothing);
    await tester.tap(find.byTooltip('Decrease quantity'));
    await tester.pumpAndSettle();
    expect(find.text('Milk'), findsOneWidget);
  });
}
