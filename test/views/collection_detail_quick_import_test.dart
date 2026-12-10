import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/shopping_text_item.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/purchase_history_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/shelf_life.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:foodsavr/views/batch_expiry_view.dart';
import 'package:foodsavr/views/collection_detail_view.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/test_translation_loader.dart';
import '../support/fake_product_repository.dart';
import '../support/app_flows.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _MockCollectionService extends Mock implements CollectionService {}

class _MockShelfLifeService extends Mock implements ShelfLifeService {}

class _FakeCollection extends Fake implements Collection {}

class _FakePreferences extends ChangeNotifier
    implements CollectionPreferencesController {
  @override
  int get expiringSoonDays => 6;

  @override
  bool get moveBoughtImmediately => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late TestTranslationLoader translations;
  late FakeProductRepository repository;
  late _MockCollectionService collectionService;
  late _FakePreferences preferences;

  const userId = 'user-1';
  const shoppingList = Collection(
    id: 'shop-1',
    name: 'Weekly Groceries',
    userId: userId,
    type: CollectionType.shoppingList,
    productIds: [],
  );
  const inventory = Collection(
    id: 'inv-1',
    name: 'Fridge',
    userId: userId,
    type: CollectionType.inventory,
    productIds: [],
  );

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(_FakeCollection());
    translations = TestTranslationLoader();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    registerFallbackValue(
      const Product(id: 'x', name: 'x', description: '', userId: 'u'),
    );
  });

  setUp(() async {
    await getIt.reset();
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    repository = FakeProductRepository();
    final shelfLife = _MockShelfLifeService();
    when(() => shelfLife.estimateExpiration(any())).thenReturn(null);
    final productService = ProductService(
      repository,
      ProductModelValidator(),
      shelfLife,
      Logger(level: Level.off),
    );
    final auth = _MockAuthService();
    when(auth.getUserId).thenReturn(userId);
    collectionService = _MockCollectionService();
    preferences = _FakePreferences();

    getIt
      ..registerSingleton<ProductService>(productService)
      ..registerSingleton<CollectionService>(collectionService)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<CollectionPreferencesController>(preferences)
      ..registerSingleton<PurchaseHistoryService>(
        PurchaseHistoryService(Logger(level: Level.off)),
      )
      ..registerSingleton<IntakeReceiptLineTracker>(
        SessionReceiptLineTracker(),
      );
    registerAppFlows();
  });

  tearDown(() {
    preferences.dispose();
    return getIt.reset();
  });

  Future<void> pumpDetail(WidgetTester tester, Collection collection) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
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
            home: CollectionDetailView(collection: collection),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'shopping list empty state shows Quick import and imports items',
    (tester) async {
      var current = shoppingList;
      when(
        () => collectionService.getCollection('shop-1'),
      ).thenAnswer((_) async => current);
      when(
        () => collectionService.loadContents(any()),
      ).thenAnswer((_) async => (current, <Product>[]));
      when(() => collectionService.addTextItems('shop-1', any())).thenAnswer((
        invocation,
      ) async {
        final added =
            invocation.positionalArguments[1]
                as Iterable<({String name, int quantity})>;
        current = current.copyWith(
          textItems: {
            for (final (index, item) in added.indexed)
              'text_$index': ShoppingTextItem(
                name: item.name,
                quantity: item.quantity,
              ),
          },
        );
      });

      await pumpDetail(tester, shoppingList);

      // The compact empty list relies on the toolbar's Quick import.
      expect(find.text('Quick import'), findsOneWidget);

      await tester.tap(find.text('Quick import').last);
      await tester.pumpAndSettle();

      expect(find.text('Quick import items'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, '2x Milk\nApples');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import 2 items'));
      await tester.pumpAndSettle();

      expect(find.text('Milk'), findsOneWidget);
      expect(find.text('Apples'), findsOneWidget);
      // Toolbar Quick import remains accessible when non-empty.
      expect(find.text('Quick import'), findsOneWidget);
    },
  );

  testWidgets('empty inventory opens registration for that inventory', (
    tester,
  ) async {
    when(
      () => collectionService.getCollection('inv-1'),
    ).thenAnswer((_) async => inventory);
    when(
      () => collectionService.loadContents(inventory),
    ).thenAnswer((_) async => (inventory, <Product>[]));

    await pumpDetail(tester, inventory);

    final register = find.widgetWithText(
      TextButton,
      'Register what you already have',
    );
    expect(register, findsOneWidget);
    expect(find.text('Quick import'), findsNothing);
    await tester.tap(register);
    await tester.pumpAndSettle();
    expect(
      tester.widget<BatchExpiryView>(find.byType(BatchExpiryView)).collectionId,
      inventory.id,
    );
  });
}
