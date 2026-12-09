import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/views/collection_list_view.dart';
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
}
