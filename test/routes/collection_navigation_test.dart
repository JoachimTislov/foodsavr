import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/app/route_intents.dart';
import 'package:foodsavr/contracts/contracts.dart';
import 'package:foodsavr/routes/page_trail.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/purchase_history_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/views/collection_detail_view.dart';
import 'package:foodsavr/views/dynamic_collection_view.dart';
import 'package:foodsavr/views/main_navigation_view.dart';
import 'package:foodsavr/widgets/common/mode_fab.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_flows.dart';

class _Auth extends Mock implements IAuthService {}

class _Products extends Mock implements ProductService {}

class _Collections extends Mock implements CollectionService {}

class _Preferences extends ChangeNotifier
    implements CollectionPreferencesController {
  @override
  int get expiringSoonDays => 5;

  @override
  bool get moveBoughtImmediately => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Collection _list(String id, String name) => Collection(
  id: id,
  name: name,
  productIds: const [],
  userId: 'user',
  type: CollectionType.shoppingList,
);

void main() {
  final weekend = _list('weekend', 'Weekend');
  final party = _list('party', 'Party');
  late _Collections collections;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    await EasyLocalization.ensureInitialized();
  });

  setUp(() async {
    await getIt.reset();
    final auth = _Auth();
    when(auth.getUserId).thenReturn('user');
    collections = _Collections();
    when(
      () => collections.resolveCounts('user', any()),
    ).thenAnswer((_) async => {});
    for (final list in [weekend, party]) {
      when(
        () => collections.getCollection(list.id),
      ).thenAnswer((_) async => list);
      when(
        () => collections.loadContents(list),
      ).thenAnswer((_) async => (list, <Product>[]));
    }
    getIt
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<ProductService>(_Products())
      ..registerSingleton<CollectionPreferencesController>(_Preferences())
      ..registerSingleton<PurchaseHistoryService>(
        PurchaseHistoryService(Logger(level: Level.off)),
      );
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  Future<void> pump(WidgetTester tester, double width) async {
    // The test font (Ahem) is far wider than the real one.
    tester.platformDispatcher.textScaleFactorTestValue = 0.3;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pages = <Widget>[
      Builder(
        builder: (context) => TextButton(
          onPressed: () => getIt<IntentRoutes>().open<void>(
            context,
            CollectionIntent(weekend.id),
          ),
          child: const Text('open weekend'),
        ),
      ),
      const Text('inventory tab'),
      const DynamicCollectionView(type: CollectionType.shoppingList),
      const Text('profile tab'),
      const Text('settings tab'),
    ];
    final router = GoRouter(
      initialLocation: '/0',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => MainNavigationView(navigationShell: shell),
          branches: [
            for (final (index, page) in pages.indexed)
              StatefulShellBranch(
                observers: [PageTrail.branches[index]],
                routes: [
                  GoRoute(
                    path: '/$index',
                    builder: (_, _) => Scaffold(body: page),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openMode(WidgetTester tester, IconData icon) async {
    await tester.tap(find.byKey(ModeFab.fabKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(icon).hitTestable().last);
    await tester.pumpAndSettle();
  }

  String openedId(WidgetTester tester) => tester
      .widget<CollectionDetailView>(find.byType(CollectionDetailView))
      .collection
      .id;

  for (final (label, stored) in [
    ('the only list', [weekend]),
    ('one of several lists', [weekend, party]),
  ]) {
    testWidgets('opening $label selects its tab, also again', (tester) async {
      when(
        () => collections.getCollectionsForUser('user'),
      ).thenAnswer((_) async => stored);
      await pump(tester, 400);

      for (var visit = 0; visit < 2; visit++) {
        await tester.tap(find.text('open weekend'));
        await tester.pumpAndSettle();

        expect(openedId(tester), 'weekend');
        expect(find.byIcon(Icons.shopping_cart), findsOneWidget);

        await openMode(tester, Icons.home_outlined);
        expect(find.byIcon(Icons.home), findsOneWidget);
      }
    });
  }
}
