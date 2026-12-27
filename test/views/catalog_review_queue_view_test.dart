import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/views/catalog_review_queue_view.dart';
import 'package:foodsavr/widgets/common/app_breadcrumbs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_translation_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];

  const reviewer = OwnerId('admin-user');
  late TestTranslationLoader translations;
  late FakeCatalogApi catalog;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    translations = TestTranslationLoader();
    await EasyLocalization.ensureInitialized();
    catalog = FakeCatalogApi()..canReview = true;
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
            home: CatalogReviewQueueView(catalog: catalog, viewer: reviewer),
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
    await catalog.submitGlobalCandidate(
      const CatalogEntry(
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
    expect(catalog.globalEntries.single.name, 'Oat drink');
    expect(catalog.reviewQueue.single.status, CatalogCandidateStatus.approved);
  });

  testWidgets('an admin rejection stays unpublished', (tester) async {
    await catalog.submitGlobalCandidate(
      const CatalogEntry(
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
    expect(catalog.globalEntries, isEmpty);
  });

  testWidgets('shows an error state with retry when loading the queue fails', (
    tester,
  ) async {
    final flaky = _FlakyCatalogApi()..failListOnce = true;
    catalog = flaky;
    await openQueue(tester);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Try Again'), findsOneWidget);

    await tester.tap(find.text('Try Again'));
    await tester.pumpAndSettle();

    expect(find.text('No products are waiting for review.'), findsOneWidget);
  });

  testWidgets('hides the AppBar back button when breadcrumbs handle back', (
    tester,
  ) async {
    final path = ValueNotifier<String>('/dashboard');
    addTearDown(path.dispose);
    tester.view.physicalSize = const Size(1200, 800);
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
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => ValueListenableBuilder<String>(
                        valueListenable: path,
                        builder: (_, value, child) =>
                            AppBreadcrumbs(pathOverride: value, child: child!),
                        child: CatalogReviewQueueView(
                          catalog: catalog,
                          viewer: reviewer,
                        ),
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsNothing);

    // Compact single-segment root hides the bar so BackButton reappears.
    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);

    // Compact nested route keeps the inline trail, hiding BackButton.
    path.value = '/settings/catalog-review';
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsNothing);
  });
}

class _FlakyCatalogApi extends FakeCatalogApi {
  bool failListOnce = false;

  @override
  Future<List<CatalogCandidate>> listReviewQueue() async {
    if (failListOnce) {
      failListOnce = false;
      throw StateError('permission-denied');
    }
    return super.listReviewQueue();
  }
}
