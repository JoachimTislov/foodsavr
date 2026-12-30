import 'dart:io';

import 'package:clock/clock.dart';
import 'package:contracts/domain_lifecycle.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/product_snapshot.dart';
import 'package:contracts/shared_catalog.dart';
import 'package:contracts/shared_catalog_command.dart';
import 'package:domain/history.dart';
import 'package:domain/local.dart';
import 'package:test/test.dart';

void main() {
  const owner = OwnerId('local-owner');
  final fixedClock = Clock.fixed(DateTime.utc(2026, 4, 15, 9, 30));

  test(
    'JsonFileStateStore persists workspace state across AppRuntime instances',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('foodsavr_domain_');
      addTearDown(() => tempDir.delete(recursive: true));
      final storePath = '${tempDir.path}/state.json';

      final runtime1 = await AppRuntime.local(
        store: JsonFileStateStore(storePath),
        clock: fixedClock,
        seedIfEmpty: true,
        seedOwnerId: owner,
      );

      final summary1 = await runtime1.getSummary(owner);
      expect(summary1.inStockEntryCount, 5);
      expect(summary1.uncheckedShoppingCount, 3);
      expect(summary1.expiringSnapshot.expired, hasLength(1));
      expect(summary1.expiringSnapshot.expiringSoon, hasLength(2));
      expect(summary1.wasteProjection.consumedUnits, greaterThan(0));
      expect(summary1.wasteProjection.discardedUnits, greaterThan(0));
      expect(summary1.topSuggestions, isNotEmpty);

      // Pause a domain to verify lifecycle mode persists too.
      await runtime1.lifecycle.setMode('inventory', DomainMode.paused);

      // Upsert a shared-catalog GTIN record and verify it persists.
      final upsertOutcome = await runtime1.sharedCatalog.upsert(
        UpsertSharedCatalogCommand(
          operationId: const OperationId('op:shared:1'),
          record: SharedCatalogRecord(
            gtin: Gtin('7040513001234'),
            name: 'Free-Range Eggs',
            category: 'dairy',
            netContent: 12,
            unit: 'pcs',
            provenance: const SharedCatalogProvenance(
              sourceId: 'cli-test',
              confidence: 0.95,
            ),
          ),
          occurredAt: fixedClock.now().toUtc(),
        ),
      );
      expect(upsertOutcome, isA<SharedCatalogUpserted>());

      // Reload from disk in a brand-new runtime instance.
      final runtime2 = await AppRuntime.local(
        store: JsonFileStateStore(storePath),
        clock: fixedClock,
      );

      expect(runtime2.lifecycle.modeOf('inventory'), DomainMode.paused);
      final entries2 = await runtime2.inventoryEntries.listEntries(owner);
      expect(entries2, hasLength(5));
      final shopping2 = await runtime2.shoppingLists.listEntries(owner);
      expect(shopping2, hasLength(3));
      final catalog2 = await runtime2.catalog.listPersonal(owner);
      expect(catalog2, hasLength(7));
      final sharedRecords = await runtime2.sharedCatalog.list();
      expect(sharedRecords, hasLength(4));
      final eggs = await runtime2.sharedCatalog.getByGtin(
        Gtin('7040513001234'),
      );
      expect(eggs?.name, 'Free-Range Eggs');

      // Learned shelf life is derived from seeded history.
      final milkShelfLife = await runtime2.suggestions.getLearnedShelfLife(
        owner,
        const ProductId('milk-whole'),
      );
      expect(milkShelfLife, isNotNull);
      expect(milkShelfLife!.medianDays, greaterThan(0));
    },
  );

  test(
    'exportOwnerData and eraseOwnerData isolate owners and erase idempotently',
    () async {
      const otherOwner = OwnerId('other-owner');
      final runtime = await AppRuntime.local(
        clock: fixedClock,
        seedIfEmpty: true,
        seedOwnerId: owner,
      );

      await runtime.inventoryEntries.addEntry(
        otherOwner,
        product: const ProductSnapshot(
          productId: ProductId('oats'),
          name: 'Rolled Oats',
        ),
        quantity: 2,
        operationId: const OperationId('other:add:oats'),
      );

      final exported = await runtime.exportOwnerData(owner);
      final domains = exported.map((s) => s.domain).toSet();
      expect(
        domains,
        containsAll([
          'catalog',
          'inventory',
          'shopping_lists',
          'history',
          'suggestions',
        ]),
      );
      final invSection = exported.firstWhere((s) => s.domain == 'inventory');
      expect(invSection.data['inventory'] as List, hasLength(5));

      await runtime.eraseOwnerData(owner);

      expect(await runtime.inventoryEntries.listEntries(owner), isEmpty);
      expect(await runtime.shoppingLists.listEntries(owner), isEmpty);
      expect(await runtime.catalog.listPersonal(owner), isEmpty);
      expect(
        await runtime.history.query(HistoryQuery(ownerId: owner)),
        isEmpty,
      );

      // Other owner and shared catalog remain untouched.
      expect(
        await runtime.inventoryEntries.listEntries(otherOwner),
        hasLength(1),
      );
      expect(await runtime.sharedCatalog.list(), hasLength(3));

      // Repeating erasure when nothing remains succeeds cleanly.
      await runtime.eraseOwnerData(owner);
      expect(await runtime.inventoryEntries.listEntries(owner), isEmpty);
    },
  );

  test(
    'ingestText parses free text, matches catalog, and commits when requested',
    () async {
      final runtime = await AppRuntime.local(
        clock: fixedClock,
        seedIfEmpty: true,
        seedOwnerId: owner,
      );

      final dryRun = await runtime.ingestText(
        owner,
        '2x Whole Milk',
        commit: false,
      );
      expect(dryRun.committed, isFalse);
      expect(dryRun.entry, isNull);
      expect(dryRun.pipelineResult.item.quantity, 2);
      expect(dryRun.pipelineResult.match.product?.id, 'milk-whole');
      expect(dryRun.inferredExpiryDate, isNotNull);

      final committed = await runtime.ingestText(
        owner,
        '2x Whole Milk',
        commit: true,
        locationId: 'fridge',
      );
      expect(committed.committed, isTrue);
      expect(committed.entry, isNotNull);
      expect(committed.entry!.product.name, 'Whole Milk');
      expect(committed.entry!.quantity, 2);
      expect(committed.entry!.locationId, 'fridge');
      expect(committed.entry!.estimated, isTrue);
    },
  );
}
