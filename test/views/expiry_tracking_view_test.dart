import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/dashboard_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/views/expiry_tracking_view.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/fake_receipt_repository.dart';
import '../helpers/fake_waste_insight_generator.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../helpers/test_translation_loader.dart';
import '../support/app_flows.dart';

class _Auth extends Mock implements IAuthService {}

class _Products extends Mock implements ProductService {}

class _Collections extends Mock implements CollectionService {}

class _Rows extends OwnedStock {
  _Rows(this.rows) : super(FakeInventoryApi());

  final List<StockedProduct> rows;

  @override
  Future<List<StockedProduct>> list(
    String? userId, {
    bool forceRefresh = false,
  }) async => rows;
}

StockedProduct _expiringIn(String id, int days) {
  final now = DateTime.now();
  return StockedProduct(
    product: Product(
      id: id,
      name: 'Product $id',
      description: '',
      userId: 'user',
    ),
    expiries: [
      ExpiryEntry(
        quantity: 1,
        expirationDate: DateTime(now.year, now.month, now.day + days),
      ),
    ],
  );
}

void main() {
  late Map<String, TestTranslationLoader> translations;
  late _Products products;
  late _Collections collections;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    translations = {
      'en': TestTranslationLoader(),
      'nb': TestTranslationLoader('nb'),
    };
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    EasyLocalization.logger.enableLevels = [];
    await initializeDateFormatting('en', null);
    await EasyLocalization.ensureInitialized();
  });

  setUp(() async {
    await getIt.reset();
    final auth = _Auth();
    when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
    when(() => auth.getUserId()).thenReturn('user');
    products = _Products();
    collections = _Collections();
    when(
      () => collections.getCollectionsForUser('user', type: any(named: 'type')),
    ).thenAnswer((_) async => []);
    final preferences = PreferencesController(
      auth,
      InMemoryPreferencesRepository(),
      Logger(level: Level.off),
    );
    final domainPreferences = CollectionPreferencesController(
      preferences,
      collections,
      Logger(level: Level.off),
    );
    getIt
      ..registerSingleton<PreferencesController>(preferences)
      ..registerSingleton<CollectionPreferencesController>(domainPreferences)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<ProductService>(products)
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<IntakeReceiptLineTracker>(
        SessionReceiptLineTracker(),
      );
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  void showStock(List<StockedProduct> rows) {
    getIt.registerSingleton<DashboardController>(
      DashboardController(
        getIt<IAuthService>(),
        collections,
        getIt<CollectionPreferencesController>(),
        FakeReceiptRepository(),
        FakeWasteInsightGenerator(),
        Logger(level: Level.off),
        _Rows(rows),
      ),
    );
  }

  Future<void> pump(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
  }) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 0.3;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: [locale],
        startLocale: locale,
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: translations[locale.languageCode]!,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: ThemeData(colorSchemeSeed: const Color(0xFF13C8EC)),
            home: const Scaffold(body: ExpiryTrackingView()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists expiring items with a register entry and no product '
      'management UI', (tester) async {
    showStock([_expiringIn('p', 3)]);
    await pump(tester);

    expect(find.text('Expiry'), findsWidgets);
    expect(find.text('Product p'), findsOneWidget);
    expect(find.text('Register what you already have'), findsOneWidget);
    // No personal-product management surfaces on the standalone view.
    expect(find.text('Add Product'), findsNothing);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('shows the empty state when nothing is tracked', (tester) async {
    showStock(const []);
    await pump(tester);

    expect(find.text('Nothing tracked yet'), findsOneWidget);
    expect(find.text('Register what you already have'), findsOneWidget);
  });
}
