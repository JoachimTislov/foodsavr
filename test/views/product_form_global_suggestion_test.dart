import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:foodsavr/views/product_form_view.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/test_translation_loader.dart';
import '../support/fake_product_repository.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _MockCollectionService extends Mock implements CollectionService {}

class _MockPreferencesController extends Mock
    implements CollectionPreferencesController {}

/// A catalog whose publication gate the test scripts (#712 AC 6).
class _ScriptedCatalog extends FakeCatalogApi {
  GlobalPublicationOutcome? outcome;
  final submittedCandidates = <CatalogEntry>[];

  @override
  Future<GlobalPublicationOutcome> submitGlobalCandidate(
    CatalogEntry candidate,
  ) async {
    submittedCandidates.add(candidate);
    final scripted = outcome;
    if (scripted != null) return scripted;
    return super.submitGlobalCandidate(candidate);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];

  const userId = 'user-1';
  const barcode = '5449000000996';

  late TestTranslationLoader translations;
  late FakeProductRepository repository;
  late _ScriptedCatalog catalog;
  late FakeInventoryApi domainInventory;
  late _MockCollectionService collectionService;
  late ProductService productService;

  setUp(() async {
    await getIt.reset();
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    translations = TestTranslationLoader();
    await EasyLocalization.ensureInitialized();

    repository = FakeProductRepository();
    catalog = _ScriptedCatalog();
    domainInventory = FakeInventoryApi();
    productService = ProductService(
      repository,
      ProductModelValidator(),
      Logger(level: Level.off),
    );
    final auth = _MockAuthService();
    when(auth.getUserId).thenReturn(userId);
    collectionService = _MockCollectionService();
    when(() => collectionService.getCollection('inv')).thenAnswer(
      (_) async => const Collection(
        id: 'inv',
        name: 'Fridge',
        productIds: [],
        userId: userId,
      ),
    );
    when(
      () => collectionService.addProductToCollection(any(), any()),
    ).thenAnswer((_) async {});

    final cameraPreference = CameraPreferenceService();
    getIt
      ..registerSingleton<ProductService>(productService)
      ..registerSingleton<CollectionService>(collectionService)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<CameraCapability>(
        CameraCapability(
          cameraPreference,
          CameraPermissionService(cameraPreference),
        ),
      );
    final preferences = _MockPreferencesController();
    when(
      () => preferences.resolveDefaultInventoryId(),
    ).thenAnswer((_) async => null);
    when(() => preferences.expiringSoonDays).thenReturn(6);
    getIt.registerSingleton<CollectionPreferencesController>(preferences);
  });

  setUpAll(() {
    registerFallbackValue(
      const Product(id: 'x', name: 'x', description: '', userId: 'u'),
    );
  });

  // The test font is wider than the real one and overflows the expiry row;
  // layout overflow is not what these tests cover.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    tester.takeException();
  }

  Future<void> openForm(WidgetTester tester) async {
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
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      ProductFormView.show(context, collectionId: 'inv'),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  Future<void> suggest(WidgetTester tester, String name) async {
    await tester.enterText(find.byType(TextFormField).first, name);
    await tester.tap(find.text('Suggest for global registry'));
    await settle(tester);
  }

  testWidgets('without the catalog the form offers no suggestion', (
    tester,
  ) async {
    await openForm(tester);

    expect(find.text('Suggest for global registry'), findsNothing);
  });

  testWidgets('sharedCatalog module off hides suggest-for-global', (
    tester,
  ) async {
    getIt.registerSingleton<CatalogApi>(catalog);
    final modules = FeatureModuleRegistry.parse(
      File(featureModuleCatalogAsset).readAsStringSync(),
      remoteEnabled: (key) => key != 'module_shared_catalog',
    );
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      FeatureModuleScope(
        modules: modules,
        child: EasyLocalization(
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
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () =>
                        ProductFormView.show(context, collectionId: 'inv'),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('open'));
    await settle(tester);

    expect(find.text('Suggest for global registry'), findsNothing);
    expect(find.text('Submit on Open Food Facts'), findsOneWidget);
  });

  testWidgets('pending: the candidate waits for admin review', (tester) async {
    getIt.registerSingleton<CatalogApi>(catalog);
    await openForm(tester);

    await suggest(tester, 'Oat drink');

    expect(
      find.text(
        '"Oat drink" was sent for admin review. '
        'It stays unpublished until it is approved.',
      ),
      findsOneWidget,
    );
    expect(catalog.submittedCandidates.single.name, 'Oat drink');
    expect(catalog.globalEntries, isEmpty);
  });

  testWidgets('the Open Food Facts action is a transparent link-out', (
    tester,
  ) async {
    final opened = <Uri>[];
    getIt.registerSingleton<CatalogApi>(catalog);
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
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => ProductFormView.show(
                    context,
                    collectionId: 'inv',
                    openUrl: (uri) async {
                      opened.add(uri);
                      return true;
                    },
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('open'));
    await settle(tester);

    expect(find.text('Submit on Open Food Facts'), findsOneWidget);
    expect(
      find.text(
        'Opens Open Food Facts so you can submit the product there yourself.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Submit on Open Food Facts'));
    await settle(tester);

    expect(opened, [openFoodFactsContributeUri()]);
  });

  testWidgets('duplicate: an Open Food Facts match stays private only', (
    tester,
  ) async {
    getIt.registerSingleton<CatalogApi>(catalog);
    catalog.outcome = GlobalPublicationDuplicateFound(
      'openfoodfacts',
      const CatalogEntry(
        id: 'off-1',
        ownerId: OwnerId('global'),
        name: 'Oat drink',
        barcode: barcode,
      ),
    );
    await openForm(tester);

    await suggest(tester, 'Oat drink');

    expect(
      find.text(
        'A product with this barcode already exists in openfoodfacts. '
        'It stays private to you only.',
      ),
      findsOneWidget,
    );
    // Nothing was published and nothing was added to the global registry.
    expect(
      catalog.globalEntries.where((entry) => entry.barcode == barcode),
      isEmpty,
    );
  });

  testWidgets('verification unavailable: the candidate stays unpublished', (
    tester,
  ) async {
    getIt.registerSingleton<CatalogApi>(catalog);
    catalog.outcome = const GlobalPublicationVerificationUnavailable(
      'openfoodfacts',
    );
    await openForm(tester);

    await suggest(tester, 'Oat drink');

    expect(
      find.text(
        'The duplicate check is unavailable right now. '
        'Your product stays unpublished until it can be checked.',
      ),
      findsOneWidget,
    );
    // Unverified: the global registry gains nothing.
    expect(catalog.globalEntries, isEmpty);
    expect(catalog.submittedCandidates, hasLength(1));
  });

  testWidgets('rejected: invalid feedback names the fields', (tester) async {
    getIt.registerSingleton<CatalogApi>(catalog);
    await openForm(tester);

    // A blank name is the gate's plainest rejection.
    await suggest(tester, '');

    expect(
      find.text(
        'The suggestion was not sent. Check the name and barcode, then try again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'a private save registers the product and survives entry actions',
    (tester) async {
      getIt
        ..registerSingleton<CatalogApi>(catalog)
        ..registerSingleton<InventoryApi>(domainInventory);
      await openForm(tester);

      await tester.enterText(find.byType(TextFormField).first, 'Oat drink');
      await tester.tap(find.widgetWithText(FilledButton, 'Add Product'));
      await settle(tester);

      // The personal catalog holds the saved registration. Stock is not
      // written onto a products document.
      final saved = catalog.personal[userId]!.values.single;
      expect(saved.name, 'Oat drink');
      expect(repository.added, isEmpty);

      // An independent entry action on the product's stock leaves the
      // private registration intact (#712 ACs 1-3).
      const owner = OwnerId(userId);
      final entry = await domainInventory.addEntry(
        owner,
        product: ProductSnapshot(
          productId: ProductId(saved.id),
          name: saved.name,
        ),
        quantity: 2,
        operationId: const OperationId('seed-op'),
      );
      await domainInventory.discardEntry(
        owner,
        entry.id,
        quantity: 1,
        operationId: const OperationId('discard-op'),
      );

      expect(catalog.personal[userId]?[saved.id]?.name, 'Oat drink');
      expect(domainInventory.entryById(entry.id.value)?.quantity, 1);
      expect(repository.products, isEmpty);
    },
  );

  testWidgets('a barcode lookup checks the personal catalog first', (
    tester,
  ) async {
    catalog.personal[userId] = {
      'cat-1': const CatalogEntry(
        id: 'cat-1',
        ownerId: OwnerId(userId),
        name: 'Oat drink',
        barcode: barcode,
      ),
    };
    getIt.registerSingleton<CatalogApi>(catalog);
    await openForm(tester);

    // The lookup field sits above the name field in the form.
    final lookup = find.byType(TextField).first;
    await tester.enterText(lookup, barcode);
    // A pump lets the field rebuild its submit button as enabled.
    await tester.pump();
    await tester.tap(find.byTooltip('Search'));
    await settle(tester);

    expect(
      find.text('You already have a product with this barcode.'),
      findsOneWidget,
    );
    // The catalog's match is offered as the candidate (#712 AC 5).
    expect(find.text('Oat drink'), findsOneWidget);
  });
}
