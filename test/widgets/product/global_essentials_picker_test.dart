import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/catalogue/testing.dart';
import 'package:foodsavr/widgets/product/global_essentials_picker.dart';
import 'package:foodsavr/widgets/product/product_icon.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_translation_loader.dart';

void main() {
  late TestTranslationLoader translations;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    translations = TestTranslationLoader();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
  });

  const essentials = [
    CatalogueEntry(
      id: 'global-milk',
      ownerId: OwnerId('global'),
      name: 'Whole Milk',
      notes: 'Fresh whole milk, 1 l',
      category: 'dairy',
      barcode: '7090000000011',
    ),
    CatalogueEntry(
      id: 'global-apples',
      ownerId: OwnerId('global'),
      name: 'Apples',
      notes: 'Fresh apples, 1 kg',
      category: 'fruits',
      barcode: '7090000000103',
    ),
    CatalogueEntry(
      id: 'global-bread',
      ownerId: OwnerId('global'),
      name: 'Wholegrain Bread',
      notes: 'Sliced loaf',
      category: 'bakery',
    ),
  ];

  Future<void> pumpPicker(WidgetTester tester, Widget child) async {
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
              body: SizedBox(width: 420, height: 500, child: child),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'loads essentials via CatalogueApi and renders icons & barcodes',
    (tester) async {
      CatalogueEntry? picked;
      await pumpPicker(
        tester,
        GlobalEssentialsPicker(
          catalogue: FakeCatalogueApi(globalEntries: essentials),
          onSelect: (entry) => picked = entry,
        ),
      );

      expect(find.text('Whole Milk'), findsOneWidget);
      expect(find.text('Apples'), findsOneWidget);
      expect(find.text('7090000000011'), findsOneWidget);
      expect(find.byType(ProductIcon), findsNWidgets(3));

      await tester.tap(find.text('Whole Milk'));
      await tester.pump();
      expect(picked?.id, 'global-milk');
    },
  );

  testWidgets('filters essentials by search query and category chips', (
    tester,
  ) async {
    await pumpPicker(
      tester,
      GlobalEssentialsPicker(products: essentials, onSelect: (_) {}),
    );

    // Filter by category chip.
    await tester.tap(find.widgetWithText(FilterChip, 'Fruits'));
    await tester.pumpAndSettle();
    expect(find.text('Apples'), findsOneWidget);
    expect(find.text('Whole Milk'), findsNothing);

    // Reset to All categories and search by barcode/name.
    await tester.tap(find.widgetWithText(FilterChip, 'All categories'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'bread');
    await tester.pumpAndSettle();
    expect(find.text('Wholegrain Bread'), findsOneWidget);
    expect(find.text('Apples'), findsNothing);

    // Search with no matches shows empty message.
    await tester.enterText(find.byType(TextField), 'zzzz-unknown');
    await tester.pumpAndSettle();
    expect(find.text('No matching essentials'), findsOneWidget);
  });

  testWidgets('supports quick-add action button per essential', (tester) async {
    CatalogueEntry? quickAdded;
    await pumpPicker(
      tester,
      GlobalEssentialsPicker(
        products: [essentials.first],
        onSelect: (_) {},
        onQuickAdd: (entry) => quickAdded = entry,
      ),
    );

    await tester.tap(find.byTooltip('Quick add'));
    await tester.pump();
    expect(quickAdded?.id, 'global-milk');
  });
}
