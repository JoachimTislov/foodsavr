import 'dart:io';

import 'package:jobs/jobs.dart';
import 'package:test/test.dart';

void main() {
  late String packageRoot;
  late JobConfigRegistry registry;

  setUpAll(() {
    packageRoot = Directory.current.path;
    registry = JobConfigRegistry.loadPackageDefaults(packageRoot: packageRoot);
  });

  test('configs declare Norway grocery scope and discount period seed', () {
    final products = registry.require(JobIds.products);
    expect(products.scope.market, 'no');
    expect(products.scope.categories, contains('grocery'));
    expect(products.sourceById('openfoodfacts'), isNotNull);
    expect(products.sourceById('openprices_dump'), isNotNull);
    expect(products.sourceById('openprices'), isNotNull);
    expect(products.sourceById('serpapi')!.enabledByDefault, isFalse);

    final discounts = registry.require(JobIds.discounts);
    expect(discounts.schedule.runAs, 'system_on_behalf_of_user');
    expect(discounts.schedule.period, JobPeriod.weekly);
    expect(discounts.schedule.seedFrom, 'shared_catalog_facts');
    expect(discounts.sourceById('openprices_dump')!.enabledByDefault, isTrue);
    expect(discounts.sourceById('serpapi')!.enabledByDefault, isFalse);
  });

  test('products job writes fixture rows into shared_catalog_facts', () async {
    final store = SqliteJobsStore.open(':memory:');
    addTearDown(store.close);
    final runner = JobsRunner(
      store: store,
      registry: registry,
      packageRoot: packageRoot,
    );

    final result = await runner.run(
      JobIds.products,
      options: const JobRunOptions(sourceIds: ['fixture']),
    );
    expect(result.status, 'ok');
    expect(result.rowsWritten, 3);
    expect(store.sharedCatalogCount(categoryScope: 'grocery'), 3);
    expect(store.schemaVersion, jobsSchemaVersion);
  });

  test('discounts requires owner and seeds from product SQL rows', () async {
    final store = SqliteJobsStore.open(':memory:');
    addTearDown(store.close);
    final runner = JobsRunner(
      store: store,
      registry: registry,
      packageRoot: packageRoot,
    );

    await runner.run(
      JobIds.products,
      options: const JobRunOptions(sourceIds: ['fixture']),
    );

    final missingOwner = await runner.run(JobIds.discounts);
    expect(missingOwner.status, 'error');
    expect(missingOwner.message, contains('owner'));

    final result = await runner.run(
      JobIds.discounts,
      options: const JobRunOptions(
        ownerId: 'user-1',
        sourceIds: ['fixture'],
        force: true,
      ),
    );
    expect(result.status, 'ok');
    expect(result.rowsWritten, greaterThan(0));
    expect(store.discountFactsCount(ownerId: 'user-1'), greaterThan(0));

    final gated = await runner.run(
      JobIds.discounts,
      options: const JobRunOptions(ownerId: 'user-1', sourceIds: ['fixture']),
    );
    expect(gated.status, 'skipped_period');
  });

  test('rejects blank provenance on shared catalog upsert', () {
    final store = SqliteJobsStore.open(':memory:');
    addTearDown(store.close);
    final outcome = store.upsertSharedCatalog(
      SharedCatalogRecord(
        gtin: Gtin('7038010009457'),
        name: 'No source',
        provenance: const SharedCatalogProvenance(
          sourceId: '  ',
          confidence: 0.5,
        ),
      ),
    );
    expect(outcome, isA<SharedCatalogRowRejected>());
  });
}
