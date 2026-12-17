import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:foodsavr/views/collection_detail_base.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../support/app_flows.dart';
import '../support/fake_product_repository.dart';
import '../support/localized_app.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _MockCollectionService extends Mock implements CollectionService {}

class _FakeCollection extends Fake implements Collection {}

class _FakePreferences extends ChangeNotifier
    implements CollectionPreferencesController {
  @override
  int get expiringSoonDays => 6;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Personal saves fail when [saveError] is set.
class _Catalog extends FakeCatalogApi {
  Object? saveError;

  @override
  Future<CatalogEntry> savePersonal(CatalogEntry entry) {
    final error = saveError;
    if (error != null) throw error;
    return super.savePersonal(entry);
  }
}

class _Harness extends CollectionDetailScaffold {
  const _Harness({required super.collection});

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends CollectionDetailState<_Harness> {
  @override
  Future<bool?> openAddProducts() async => null;

  @override
  Widget buildFab(BuildContext context) => const SizedBox.shrink();

  @override
  Widget buildDetail(BuildContext context) {
    return ListView(
      children: [
        for (final product in products)
          ListTile(
            title: Text(product.name),
            trailing: TextButton(
              onPressed: () => editProduct(product),
              child: const Text('Edit'),
            ),
          ),
      ],
    );
  }
}

void main() {
  const userId = 'user-1';
  const fridge = Collection(
    id: 'fridge',
    name: 'Fridge',
    userId: userId,
    productIds: ['milk'],
  );

  late _Catalog catalog;
  late _MockCollectionService collections;
  late _FakePreferences preferences;
  late int loads;

  setUpAll(() async {
    registerFallbackValue(_FakeCollection());
    await setUpLocalizedApp();
  });

  setUp(() async {
    await getIt.reset();
    loads = 0;
    catalog = _Catalog();
    collections = _MockCollectionService();
    preferences = _FakePreferences();
    final inventory = FakeInventoryApi();
    final auth = _MockAuthService();
    when(auth.getUserId).thenReturn(userId);
    when(
      () => collections.getCollection('fridge'),
    ).thenAnswer((_) async => fridge);
    when(() => collections.loadContents(any())).thenAnswer((_) async {
      loads += 1;
      final name = loads == 1 ? 'Milk' : 'Oat milk';
      return (
        fridge,
        [
          Product(
            id: 'milk',
            name: name,
            description: '',
            userId: userId,
            category: 'dairy',
          ),
        ],
      );
    });
    getIt
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<CatalogApi>(catalog)
      ..registerSingleton<InventoryApi>(inventory)
      ..registerSingleton<InventoryEntryApi>(inventory)
      ..registerSingleton<ProductService>(
        ProductService(
          FakeProductRepository(),
          ProductModelValidator(),
          Logger(level: Level.off),
        ),
      )
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<CollectionPreferencesController>(preferences);
    registerAppFlows();
  });

  tearDown(() {
    preferences.dispose();
    return getIt.reset();
  });

  Future<void> pumpDetail(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpLocalized(tester, const _Harness(collection: fridge));
  }

  Future<void> openEditor(WidgetTester tester) async {
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
  }

  void closeSheet(WidgetTester tester, [bool? result]) {
    Navigator.of(tester.element(find.text('Edit Product'))).pop(result);
  }

  testWidgets('a saved edit refreshes the collection details', (tester) async {
    await pumpDetail(tester);
    expect(find.text('Milk'), findsOneWidget);

    await openEditor(tester);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(find.text('Oat milk'), findsOneWidget);
    expect(find.text('Edit Product'), findsNothing);
    expect(loads, 2);
  });

  testWidgets('an explicit cancel keeps the details and shows no error', (
    tester,
  ) async {
    await pumpDetail(tester);
    await openEditor(tester);
    closeSheet(tester, false);
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Oat milk'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(loads, 1);
  });

  testWidgets('dismissing the sheet keeps the details and shows no error', (
    tester,
  ) async {
    await pumpDetail(tester);
    await openEditor(tester);
    closeSheet(tester);
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Oat milk'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(loads, 1);
  });

  testWidgets('a failed save is reported and does not refresh', (tester) async {
    catalog.saveError = StateError('offline');
    await pumpDetail(tester);
    await openEditor(tester);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(find.text('Could not save the product. Try again.'), findsOneWidget);
    expect(find.text('Edit Product'), findsOneWidget);
    expect(find.text('Milk'), findsWidgets);
    expect(find.text('Oat milk'), findsNothing);
    expect(loads, 1);

    closeSheet(tester);
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Oat milk'), findsNothing);
    expect(loads, 1);
  });
}
