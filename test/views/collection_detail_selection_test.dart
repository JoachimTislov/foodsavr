import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_bulk_items_repository.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/bulk_items_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:foodsavr/views/collection_detail_view.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/feature_modules.dart';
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

/// Membership by collection id, moved as the real repository does.
class _FakeBulkRepository implements IBulkItemsRepository {
  final Map<String, Set<String>> members;

  _FakeBulkRepository(this.members);

  @override
  Future<BulkUndo> move(
    String userId,
    Set<String> productIds, {
    required String toId,
    String? fromId,
    void Function()? onRejected,
  }) async {
    final before = {
      for (final MapEntry(:key, :value) in members.entries) key: {...value},
    };
    members[fromId]!.removeAll(productIds);
    members[toId]!.addAll(productIds);
    return () async => members.addAll(before);
  }

  @override
  Future<BulkDeletion> delete(
    String userId,
    Set<String> productIds, {
    String? listId,
    Set<String> textItemIds = const {},
    void Function()? onRejected,
  }) => throw UnimplementedError();
}

void main() {
  const userId = 'user-1';
  final products = [
    for (final name in ['Milk', 'Bread', 'Eggs', 'Rice'])
      Product(id: name, name: name, description: '', userId: userId),
  ];
  const fridge = Collection(
    id: 'fridge',
    name: 'Fridge',
    userId: userId,
    productIds: [],
  );
  const pantry = Collection(
    id: 'pantry',
    name: 'Pantry',
    userId: userId,
    productIds: [],
  );

  late Map<String, Set<String>> members;

  setUpAll(() async {
    registerFallbackValue(_FakeCollection());
    await setUpLocalizedApp();
  });

  setUp(() async {
    await getIt.reset();
    SharedPreferences.setMockInitialValues({});
    members = {
      'fridge': {for (final product in products) product.id},
      'pantry': {},
    };
    final collections = _MockCollectionService();
    when(
      () => collections.getCollection('fridge'),
    ).thenAnswer((_) async => fridge);
    when(() => collections.loadContents(any())).thenAnswer(
      (_) async => (
        fridge.copyWith(productIds: members['fridge']!.toList()),
        products.where((p) => members['fridge']!.contains(p.id)).toList(),
      ),
    );
    when(
      () => collections.getCollectionsForUser(
        userId,
        type: CollectionType.inventory,
      ),
    ).thenAnswer((_) async => [fridge, pantry]);
    final productService = ProductService(
      FakeProductRepository(products),
      ProductModelValidator(),
      Logger(level: Level.off),
    );
    getIt.registerSingleton<ProductService>(productService);
    getIt.registerSingleton<CollectionService>(collections);
    getIt.registerSingleton<CollectionPreferencesController>(
      _FakePreferences(),
    );
    getIt.registerSingleton(
      BulkItemsService(
        _FakeBulkRepository(members),
        productService,
        Logger(level: Level.off),
      ),
    );
    getIt.registerSingleton<IAuthService>(_MockAuthService());
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  testWidgets('selected items move to another inventory and back on Undo', (
    tester,
  ) async {
    await pumpLocalized(tester, const CollectionDetailView(collection: fridge));

    await tester.longPress(find.text('Milk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bread'));
    await tester.tap(find.text('Eggs'));
    await tester.pumpAndSettle();
    expect(find.text('3 selected'), findsOneWidget);

    await tester.tap(find.byTooltip('Move to…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pantry'));
    await tester.pumpAndSettle();

    expect(members['pantry'], {'Milk', 'Bread', 'Eggs'});
    expect(members['fridge'], {'Rice'});
    expect(find.text('Milk'), findsNothing);
    expect(find.text('3 selected'), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(members['pantry'], isEmpty);
    expect(members['fridge'], hasLength(4));
    expect(find.text('Milk'), findsOneWidget);
  });

  testWidgets(
    'selection move writes nothing when inventory turns off while the dialog is open',
    (tester) async {
      final resolver = liveResolver();
      await pumpLocalized(
        tester,
        FeatureModuleResolverScope(
          resolver: resolver,
          child: const CollectionDetailView(collection: fridge),
        ),
      );

      await tester.longPress(find.text('Milk'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move to…'));
      await tester.pumpAndSettle();
      expect(find.text('Pantry'), findsOneWidget);

      await resolver.setHidden(FeatureModuleIds.inventory, true);
      await tester.pump();
      expect(find.text('Pantry'), findsOneWidget);
      await tester.tap(find.text('Pantry'));
      await tester.pump();

      expect(members['fridge'], contains('Milk'));
      expect(members['pantry'], isEmpty);
    },
  );
}
