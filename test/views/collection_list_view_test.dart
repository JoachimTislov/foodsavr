import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/views/collection_list_view.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_translation_loader.dart';
import '../support/app_flows.dart';

/// Full-width rounded banner behind [title].
Iterable<Container> _decorativeBanners(WidgetTester tester, Finder title) {
  return tester
      .widgetList<Container>(
        find.ancestor(of: title, matching: find.byType(Container)),
      )
      .where((container) {
        final decoration = container.decoration;
        if (decoration is! BoxDecoration) return false;
        final radius = decoration.borderRadius;
        return radius is BorderRadius &&
            radius.topLeft.x == 0 &&
            radius.bottomLeft.x >= 16;
      });
}

class _Auth extends Mock implements IAuthService {}

class _Products extends Mock implements ProductService {}

class _Collections extends Mock implements CollectionService {}

class _Preferences extends ChangeNotifier
    implements CollectionPreferencesController {
  @override
  int get expiringSoonDays => 5;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _pantry = Collection(
  id: 'c1',
  name: 'Pantry',
  productIds: [],
  userId: 'user',
);

void main() {
  setUpAll(() async {
    registerFallbackValue(CollectionType.inventory);
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    await EasyLocalization.ensureInitialized();
  });

  late _Collections collections;

  setUp(() async {
    await getIt.reset();
    final auth = _Auth();
    when(() => auth.getUserId()).thenReturn('user');
    collections = _Collections();
    when(
      () => collections.getCollectionsForUser('user'),
    ).thenAnswer((_) async => [_pantry]);
    when(
      () => collections.resolveCounts('user', any()),
    ).thenAnswer((_) async => {'c1': 0});
    getIt
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<ProductService>(_Products())
      ..registerSingleton<CollectionPreferencesController>(_Preferences());
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  testWidgets('list titles sit in a compact header on phone and desktop', (
    tester,
  ) async {
    when(
      () => collections.getCollectionsForUser('user'),
    ).thenAnswer((_) async => []);
    Future<void> show(Size size, CollectionType type, String title) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en')],
          startLocale: const Locale('en'),
          saveLocale: false,
          path: 'assets/translations',
          assetLoader: TestTranslationLoader(),
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: CollectionListView(typeFilter: type),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final heading = find.text(title);
      expect(heading, findsOneWidget);
      expect(_decorativeBanners(tester, heading), isEmpty);
      expect(tester.takeException(), isNull);
    }

    await show(const Size(360, 800), CollectionType.inventory, 'My Inventory');
    await show(
      const Size(1200, 900),
      CollectionType.shoppingList,
      'Shopping List',
    );
  });

  FloatingActionButton fab(WidgetTester tester) =>
      tester.widget(find.byType(FloatingActionButton));

  testWidgets('the add button shows a busy state while a create runs', (
    tester,
  ) async {
    final pending = Completer<Collection>();
    when(
      () => collections.createWithDefaultName(
        any(),
        any(),
        baseName: any(named: 'baseName'),
      ),
    ).thenAnswer((_) => pending.future);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        child: const MaterialApp(
          home: CollectionListView(typeFilter: CollectionType.inventory),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(fab(tester).onPressed, isNotNull);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump();

    expect(fab(tester).onPressed, isNull);
    expect(
      find.descendant(
        of: find.byType(FloatingActionButton),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );

    pending.completeError(StateError('offline'));
    await tester.pumpAndSettle();

    expect(fab(tester).onPressed, isNotNull);
    expect(find.byIcon(Icons.add), findsOneWidget);
  });

  testWidgets(
    'inventory off keeps stored inventories and hides Add Inventory',
    (tester) async {
      final catalog = File(featureModuleCatalogAsset).readAsStringSync();
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en')],
          startLocale: const Locale('en'),
          saveLocale: false,
          path: 'assets/translations',
          assetLoader: TestTranslationLoader(),
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: FeatureModuleScope(
                modules: FeatureModuleRegistry.parse(
                  catalog,
                  remoteEnabled: (key) => key != 'module_inventory',
                ),
                child: const CollectionListView(
                  typeFilter: CollectionType.inventory,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pantry'), findsOneWidget);
      expect(find.byTooltip('Add Inventory'), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
    },
  );
}
