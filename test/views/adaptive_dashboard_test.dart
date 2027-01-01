import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/constants/adaptive_layout.dart';
import 'package:foodsavr/controllers/dashboard_controller.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/views/dashboard_view.dart';
import 'package:foodsavr/widgets/collection/collection_kickstart_card.dart';
import 'package:foodsavr/widgets/common/action_dock.dart';
import 'package:foodsavr/widgets/common/content_constraint.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_action_button.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_collections_section.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_entry_points.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_insights_section.dart';
import 'package:foodsavr/widgets/dashboard/insight_tile.dart';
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

void main() {
  late TestTranslationLoader translations;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    translations = TestTranslationLoader();
    // Use the SDK’s Material font so 2x tests reflect actual text widths.
    final flutterArtifacts = File(
      Platform.resolvedExecutable,
    ).parent.parent.parent;
    final roboto = File.fromUri(
      flutterArtifacts.uri.resolve('material_fonts/Roboto-Regular.ttf'),
    );
    await (FontLoader(
      'TestRoboto',
    )..addFont(roboto.readAsBytes().then(ByteData.sublistView))).load();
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
    final products = _Products();

    // A started account; the empty one is covered by the kickstart tests.
    when(() => products.getProducts('user')).thenAnswer(
      (_) async => [
        const Product(id: 'p', name: 'Rice', description: '', userId: 'user'),
      ],
    );
    final collections = _Collections();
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
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<ProductService>(products)
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<PreferencesController>(preferences)
      ..registerSingleton<CollectionPreferencesController>(domainPreferences)
      ..registerSingleton<DashboardController>(
        DashboardController(
          auth,
          collections,
          domainPreferences,
          FakeReceiptRepository(),
          FakeWasteInsightGenerator(),
          Logger(level: Level.off),
          _Rows(const [
            StockedProduct(
              product: Product(
                id: 'p',
                name: 'Rice',
                description: '',
                userId: 'user',
              ),
              nonExpiringQuantity: 1,
            ),
          ]),
        ),
      );
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  void showStock(List<StockedProduct> rows) {
    final previous = getIt<DashboardController>();
    getIt.unregister<DashboardController>();
    previous.dispose();
    getIt.registerSingleton<DashboardController>(
      DashboardController(
        getIt<IAuthService>(),
        getIt<CollectionService>(),
        getIt<CollectionPreferencesController>(),
        FakeReceiptRepository(),
        FakeWasteInsightGenerator(),
        Logger(level: Level.off),
        _Rows(rows),
      ),
    );
  }

  /// Reports a back camera, so scan actions show unless a test opts out.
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

  Future<void> pump(
    WidgetTester tester,
    double width, {
    double height = 900,
    double textScale = 0.3,
    bool camera = true,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    mockCameras(tester, present: camera);
    // The test font (Ahem) is far wider than the real one.
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: translations,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: textScale == 2 ? ThemeData(fontFamily: 'TestRoboto') : null,
            home: const Scaffold(body: DashboardView()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final contentColumn = find
      .descendant(
        of: find.byType(ContentConstraint),
        matching: find.byType(Column),
      )
      .first;

  Finder section(CollectionType type) => find.byWidgetPredicate(
    (widget) => widget is DashboardCollectionsSection && widget.type == type,
  );

  for (final width in [400.0, 700.0, 1600.0]) {
    testWidgets(
      'column below the medium breakpoint and a section grid above it at $width px',
      (tester) async {
        // No camera: the empty inventory kickstart carries the manual add.
        await pump(tester, width, camera: false);

        expect(tester.takeException(), isNull);
        expect(find.text('Quick Actions').hitTestable(), findsOneWidget);
        final column = tester.getRect(contentColumn);
        expect(column.width, lessThanOrEqualTo(AdaptiveLayout.pageMaxWidth));
        // Actions sit above insights so the first screen keeps them reachable.
        final insights = tester.getRect(find.byType(DashboardInsightsSection));
        final actions = tester.getRect(find.byType(DashboardEntryPoints));
        expect(actions.bottom, lessThanOrEqualTo(insights.top));
        expect(insights.left, closeTo(actions.left, 1));
        expect(actions.overlaps(insights), isFalse);

        final inventory = tester.getRect(section(CollectionType.inventory));
        final shopping = tester.getRect(section(CollectionType.shoppingList));
        expect(inventory.overlaps(shopping), isFalse);
        expect(inventory.overlaps(insights), isFalse);
        expect(shopping.overlaps(insights), isFalse);
        expect(inventory.left, greaterThanOrEqualTo(0));
        expect(shopping.right, lessThanOrEqualTo(width));

        final grid = width >= AdaptiveLayout.mediumBreakpoint;
        if (grid) {
          expect(shopping.left, greaterThanOrEqualTo(inventory.right - 1));
          expect(inventory.top, closeTo(shopping.top, 1));
        } else {
          expect(shopping.top, greaterThanOrEqualTo(inventory.bottom - 1));
          expect(inventory.left, closeTo(shopping.left, 1));
        }

        // The bespoke '+ Add product' header button is gone: neither section
        // header offers it at any width.
        Finder headerOf(CollectionType type) => find.descendant(
          of: section(type),
          matching: find.byType(ActionDock),
        );
        for (final type in [
          CollectionType.inventory,
          CollectionType.shoppingList,
        ]) {
          expect(
            find.descendant(
              of: headerOf(type),
              matching: find.text('Add Product'),
            ),
            findsNothing,
          );
        }
        // Without a camera the empty inventory kickstart carries the manual
        // add action instead of a scanner promise.
        expect(
          find.descendant(
            of: find.descendant(
              of: section(CollectionType.inventory),
              matching: find.byType(CollectionKickstartCard),
            ),
            matching: find.text('Add Product'),
          ),
          findsOneWidget,
        );
      },
    );
  }

  for (final width in [400.0, 1000.0]) {
    testWidgets('estimated-count banner sits inside Insights at $width px', (
      tester,
    ) async {
      showStock([
        StockedProduct(
          product: const Product(
            id: 'p',
            name: 'Rice',
            description: '',
            userId: 'user',
          ),
          expiries: [
            ExpiryEntry(
              quantity: 1,
              expirationDate: DateTime(2030, 1, 1),
              estimated: true,
            ),
          ],
        ),
      ]);
      await pump(tester, width);

      const banner = '1 items have estimated dates';
      final bannerText = find.text(banner);
      expect(
        find.descendant(
          of: find.byType(DashboardInsightsSection),
          matching: bannerText,
        ),
        findsOneWidget,
      );
      final card = find
          .ancestor(of: bannerText, matching: find.byType(Card))
          .first;
      final column = tester.widget<Column>(contentColumn);
      expect(column.children.contains(tester.widget(card)), isFalse);
      expect(
        tester
            .getRect(find.byType(DashboardInsightsSection))
            .contains(tester.getCenter(bannerText)),
        isTrue,
      );
    });
  }

  testWidgets('Quick Actions stays on the first screen at phone height', (
    tester,
  ) async {
    await pump(tester, 400, height: 700);

    expect(find.text('Quick Actions').hitTestable(), findsOneWidget);
    expect(
      tester.getRect(find.byType(DashboardEntryPoints)).bottom,
      lessThanOrEqualTo(700),
    );
  });

  testWidgets('quick actions and insights keep clear of each other at 2x', (
    tester,
  ) async {
    await pump(tester, 360, textScale: 2);

    expect(tester.takeException(), isNull);
    for (final type in [InsightTile, DashboardActionButton]) {
      final rects = [
        for (final element in find.byType(type).evaluate())
          tester.getRect(find.byWidget(element.widget)),
      ];
      for (final rect in rects) {
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(360));
      }
      for (var i = 0; i < rects.length; i++) {
        for (var j = i + 1; j < rects.length; j++) {
          expect(rects[i].overlaps(rects[j]), isFalse);
        }
      }
    }
  });

  testWidgets('an action shown by an insight tile is not in Quick Actions', (
    tester,
  ) async {
    // Rice has no expiry, and there is no receipt or shopping list.
    await pump(tester, 700);

    for (final label in ['Date stock', 'Scan Receipt', 'New Shopping List']) {
      expect(find.text(label), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(DashboardInsightsSection),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }
    // The product statistic has data, so its action stays a quick action.
    expect(
      find.descendant(
        of: find.byType(DashboardEntryPoints),
        matching: find.text('Add Product'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('without a camera the dashboard hides every scan action', (
    tester,
  ) async {
    // Rice has no expiry, and there is no receipt or shopping list.
    await pump(tester, 700, camera: false);

    // No quick-action or insight tile offers a scan (#1251).
    expect(find.text('Scan Receipt'), findsNothing);
    expect(find.text('No camera available'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(DashboardEntryPoints),
        matching: find.text('Scan Receipt'),
      ),
      findsNothing,
    );
    // Non-camera actions stay.
    expect(find.text('Add Product'), findsWidgets);
    expect(find.text('Date stock'), findsOneWidget);
    expect(find.text('New Shopping List'), findsOneWidget);
  });
}
