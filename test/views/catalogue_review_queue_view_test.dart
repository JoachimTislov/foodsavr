import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/catalogue/testing.dart';
import 'package:foodsavr/views/catalogue_review_queue_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_translation_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];

  const reviewer = OwnerId('admin-user');
  late TestTranslationLoader translations;
  late FakeCatalogueApi catalogue;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    translations = TestTranslationLoader();
    await EasyLocalization.ensureInitialized();
    catalogue = FakeCatalogueApi()..canReview = true;
  });

  Future<void> openQueue(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1200);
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
            home: CatalogueReviewQueueView(
              catalogue: catalogue,
              viewer: reviewer,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an empty queue says nothing is waiting', (tester) async {
    await openQueue(tester);
    expect(find.text('No products are waiting for review.'), findsOneWidget);
  });

  testWidgets('an admin publishes a queued candidate', (tester) async {
    await catalogue.submitGlobalCandidate(
      const CatalogueEntry(
        id: 'cand-1',
        ownerId: OwnerId('owner-1'),
        name: 'Oat drink',
        barcode: '5449000000996',
      ),
    );
    await openQueue(tester);

    expect(find.text('Oat drink'), findsOneWidget);
    expect(find.text('5449000000996'), findsOneWidget);
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();

    expect(
      find.text('"Oat drink" was published to the global registry.'),
      findsOneWidget,
    );
    expect(catalogue.globalEntries.single.name, 'Oat drink');
    expect(
      catalogue.reviewQueue.single.status,
      CatalogueCandidateStatus.approved,
    );
  });

  testWidgets('an admin rejection stays unpublished', (tester) async {
    await catalogue.submitGlobalCandidate(
      const CatalogueEntry(
        id: 'cand-1',
        ownerId: OwnerId('owner-1'),
        name: 'Oat drink',
      ),
    );
    await openQueue(tester);

    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();

    expect(
      find.text('"Oat drink" was rejected and stays unpublished.'),
      findsOneWidget,
    );
    expect(catalogue.globalEntries, isEmpty);
  });
}
