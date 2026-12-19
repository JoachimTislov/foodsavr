import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_lifecycle.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/shopping_lists/api.dart';
import 'package:foodsavr/domains/shopping_lists/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/purchase_history_service.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:foodsavr/views/collection_detail_view.dart';
import 'package:foodsavr/views/shopping_list_detail_view.dart';
import 'package:foodsavr/widgets/collection/add_text_item_field.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../helpers/test_translation_loader.dart';
import '../support/app_flows.dart';
import '../support/fake_product_repository.dart';

class _RemoteConfig extends Mock implements FirebaseRemoteConfig {}

class _MockCollectionService extends Mock implements CollectionService {}

class _MockAuthService extends Mock implements IAuthService {}

class _FakePreferences extends ChangeNotifier
    implements CollectionPreferencesController {
  @override
  int get expiringSoonDays => 6;

  @override
  bool moveBoughtImmediately = true;

  @override
  Future<String?> resolveDefaultInventoryId({String? userId}) async => 'inv-1';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The runtime domain modes, with the inventory's mode under test control.
class _MutableLifecycle implements DomainLifecycle {
  final Map<String, DomainMode> modes = {};

  @override
  DomainMode modeOf(String domainId) => modes[domainId] ?? DomainMode.active;

  @override
  bool isActive(String domainId) => modeOf(domainId) == DomainMode.active;

  @override
  bool isPaused(String domainId) => modeOf(domainId) == DomainMode.paused;

  @override
  bool isDisabled(String domainId) => modeOf(domainId) == DomainMode.disabled;

  @override
  Future<void> setMode(String domainId, DomainMode mode) async {
    modes[domainId] = mode;
  }

  @override
  Future<void> load() async {}

  @override
  void requireActive(String domainId) {
    if (!isActive(domainId)) {
      throw DomainPausedException(domainId: domainId, mode: modeOf(domainId));
    }
  }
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
  const owner = OwnerId(userId);

  late TestTranslationLoader translations;
  late FakeProductRepository repository;
  late _MockCollectionService collections;
  late _MutableLifecycle lifecycle;
  late FakeInventoryApi domainInventory;
  late FakeShoppingListsApi domainShopping;
  late _FakePreferences preferences;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(
      const Collection(id: 'x', name: 'x', productIds: [], userId: 'u'),
    );
    registerFallbackValue(
      RemoteConfigSettings(
        fetchTimeout: Duration.zero,
        minimumFetchInterval: Duration.zero,
      ),
    );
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
    collections = _MockCollectionService();
    lifecycle = _MutableLifecycle();
    domainInventory = FakeInventoryApi();
    domainShopping = FakeShoppingListsApi(
      inventory: domainInventory,
      lifecycle: lifecycle,
    );
    when(
      () => collections.getCollection('shop-1'),
    ).thenAnswer((_) async => shoppingList);
    when(
      () => collections.loadContents(any()),
    ).thenAnswer((_) async => (shoppingList, [milk]));

    final auth = _MockAuthService();
    when(auth.getUserId).thenReturn(userId);
    getIt
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<ProductService>(
        ProductService(
          repository,
          ProductModelValidator(),
          Logger(level: Level.off),
        ),
      )
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<PurchaseHistoryService>(
        PurchaseHistoryService(Logger(level: Level.off)),
      )
      ..registerSingleton<CollectionPreferencesController>(
        preferences = _FakePreferences(),
      );
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  Future<void> pumpList(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1400);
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
            home: const CollectionDetailView(collection: shoppingList),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Queues one buy of Milk while inventory is paused (D8).
  Future<void> queueBuy() async {
    await domainShopping.addEntry(
      owner,
      listId: 'shop-1',
      product: const ProductSnapshot(
        productId: ProductId('milk'),
        name: 'Milk',
      ),
    );
    final entries = await domainShopping.listEntries(owner);
    await domainShopping.markBought(owner, entries.single.id);
  }

  testWidgets('without the outbox the list shows no indicator', (tester) async {
    await pumpList(tester);

    expect(find.text('Replay now'), findsNothing);
    expect(find.byType(AddTextItemField), findsOneWidget);
  });

  testWidgets('queued buys surface a paused indicator without replay', (
    tester,
  ) async {
    lifecycle.modes['inventory'] = DomainMode.paused;
    await queueBuy();
    getIt
      ..registerSingleton<PendingOutboxApi>(domainShopping)
      ..registerSingleton<DomainLifecycle>(lifecycle);
    await pumpList(tester);

    expect(
      find.text('1 bought item(s) are waiting to move into inventory.'),
      findsOneWidget,
    );
    expect(find.text('Inventory is paused right now.'), findsOneWidget);
    // While inventory stays paused there is nothing a replay could do.
    expect(find.text('Replay now'), findsNothing);
  });

  testWidgets('an active inventory offers replay and applies the buy', (
    tester,
  ) async {
    lifecycle.modes['inventory'] = DomainMode.paused;
    await queueBuy();
    getIt
      ..registerSingleton<PendingOutboxApi>(domainShopping)
      ..registerSingleton<DomainLifecycle>(lifecycle);

    // Inventory resumes before the list is opened.
    lifecycle.modes['inventory'] = DomainMode.active;
    await pumpList(tester);

    expect(find.text('Replay now'), findsOneWidget);
    await tester.tap(find.text('Replay now'));
    await tester.pumpAndSettle();

    // The queued buy handed its units to inventory exactly once (D8).
    expect(await domainShopping.listPending(owner), isEmpty);
    expect(domainInventory.stockOf(const ProductId('milk')), 1);
    expect(find.text('1 bought item(s) moved into inventory.'), findsOneWidget);
    // A replayed indicator is gone.
    expect(
      find.text('1 bought item(s) are waiting to move into inventory.'),
      findsNothing,
    );
  });

  testWidgets('free-text items keep working while buys queue', (tester) async {
    lifecycle.modes['inventory'] = DomainMode.paused;
    await queueBuy();
    getIt
      ..registerSingleton<PendingOutboxApi>(domainShopping)
      ..registerSingleton<DomainLifecycle>(lifecycle);
    when(
      () => collections.addTextItems('shop-1', any()),
    ).thenAnswer((_) async {});
    await pumpList(tester);

    final field = find.descendant(
      of: find.byType(AddTextItemField),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, 'Bread');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    verify(() => collections.addTextItems('shop-1', any())).called(1);
    // The queued indicator did not crowd out the list itself.
    expect(
      find.text('1 bought item(s) are waiting to move into inventory.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'an open shopping list closes when shopping lists turn off, even under a sheet',
    (tester) async {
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
      final resolver = FeatureModuleResolver(catalog, remote, preferences);
      addTearDown(resolver.dispose);
      await remote.start();

      tester.view.physicalSize = const Size(800, 1400);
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
              home: FeatureModuleResolverScope(
                resolver: resolver,
                child: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () {
                        Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => FeatureModuleResolverScope(
                              resolver: resolver,
                              child: const CollectionDetailView(
                                collection: shoppingList,
                              ),
                            ),
                          ),
                        );
                      },
                      child: const Text('open list'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open list'));
      await tester.pumpAndSettle();
      expect(find.byType(CollectionDetailView), findsOneWidget);

      final listContext = tester.element(find.byType(CollectionDetailView));
      showModalBottomSheet<void>(
        context: listContext,
        builder: (_) => const SizedBox(height: 80, child: Text('sheet')),
      );
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsOneWidget);

      server['module_shopping_lists'] = false;
      updates.add(RemoteConfigUpdate({'module_shopping_lists'}));
      await tester.pumpAndSettle();

      expect(find.byType(CollectionDetailView), findsNothing);
      expect(find.text('sheet'), findsNothing);
      expect(find.text('open list'), findsOneWidget);
    },
  );

  testWidgets(
    'check-off writes nothing when shopping lists turn off while the list is open',
    (tester) async {
      preferences.moveBoughtImmediately = false;
      final resolver = liveResolver();
      tester.view.physicalSize = const Size(800, 1400);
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
              home: FeatureModuleResolverScope(
                resolver: resolver,
                child: const ShoppingListDetailView(collection: shoppingList),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Milk'), findsOneWidget);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);

      await resolver.setHidden(FeatureModuleIds.shoppingLists, true);
      await tester.pump();

      expect(find.byType(Checkbox), findsOneWidget);
      await tester.tap(find.byType(Checkbox));
      await tester.pump();

      expect(find.text('Milk'), findsOneWidget);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      expect(
        await getIt<PurchaseHistoryService>().loadChecked('shop-1'),
        isEmpty,
      );
    },
  );

  testWidgets(
    'adding a free-text item writes nothing when shopping lists turn off',
    (tester) async {
      when(
        () => collections.addTextItems('shop-1', any()),
      ).thenAnswer((_) async {});
      final resolver = liveResolver();
      tester.view.physicalSize = const Size(800, 1400);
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
              home: FeatureModuleResolverScope(
                resolver: resolver,
                child: const ShoppingListDetailView(collection: shoppingList),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await resolver.setHidden(FeatureModuleIds.shoppingLists, true);
      await tester.pump();

      final field = find.descendant(
        of: find.byType(AddTextItemField),
        matching: find.byType(TextField),
      );
      expect(field, findsOneWidget);
      await tester.enterText(field, 'Bread');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      verifyNever(() => collections.addTextItems('shop-1', any()));
    },
  );
}
