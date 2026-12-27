import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/insights/api.dart';

import 'helpers.dart';

void main() {
  group('activity feed', () {
    test('maps every event variant to its kind, newest first', () async {
      final h = InsightsHarness();
      await h.rawHistory.record(
        stockAdded('e-added', ownerA, now.subtract(const Duration(days: 1)), [
          line(milk, 2),
          line(bread, 1),
        ]),
      );
      await h.rawHistory.record(
        stockConsumed(
          'e-consumed',
          ownerA,
          now.subtract(const Duration(days: 2)),
          [line(milk, 2)],
        ),
      );
      await h.rawHistory.record(
        stockDiscarded(
          'e-discarded',
          ownerA,
          now.subtract(const Duration(days: 3)),
          [line(bread, 3)],
        ),
      );
      await h.rawHistory.record(
        stockEffectReverted(
          'e-reverted',
          ownerA,
          now.subtract(const Duration(days: 4)),
          shortfall: 2,
        ),
      );
      await h.rawHistory.record(
        itemBought(
          'e-bought',
          ownerA,
          now.subtract(const Duration(days: 5)),
          milk,
          4,
        ),
      );
      await h.rawHistory.record(
        itemBuyRejected(
          'e-rejected',
          ownerA,
          now.subtract(const Duration(days: 6)),
          bread,
          1,
        ),
      );
      await h.rawHistory.record(
        purchaseRecorded(
          'e-purchase',
          ownerA,
          now.subtract(const Duration(days: 7)),
          items: [
            purchasedItem(milk, 2, 12.5, 'NOK'),
            purchasedItem(bread, 1, 20.0, 'NOK'),
          ],
          store: 'REMA 1000',
        ),
      );

      final feed = await h.api.getActivityFeed(ownerA);

      expect(feed.map((entry) => entry.eventId), [
        'e-added',
        'e-consumed',
        'e-discarded',
        'e-reverted',
        'e-bought',
        'e-rejected',
        'e-purchase',
      ]);
      expect(feed.map((entry) => entry.kind), [
        ActivityKind.added,
        ActivityKind.consumed,
        ActivityKind.discarded,
        ActivityKind.reverted,
        ActivityKind.bought,
        ActivityKind.buyRejected,
        ActivityKind.purchaseObserved,
      ]);
      final added = feed.first;
      expect(added.quantity, 3);
      expect(added.summaryName, 'Milk');
      expect(added.sourceEvent, isA<StockAdded>());
      final consumed = feed[1];
      expect(consumed.quantity, 2);
      expect(consumed.summaryName, 'Milk');
      final reverted = feed[3];
      expect(reverted.quantity, 0);
      expect(reverted.shortfall, 2);
      expect(reverted.summaryName, isNull);
      final bought = feed[4];
      expect(bought.quantity, 4);
      expect(bought.summaryName, 'Milk');
      final rejected = feed[5];
      expect(rejected.quantity, 1);
      expect(rejected.summaryName, 'Bread');
      final purchase = feed[6];
      expect(purchase.quantity, 3);
      expect(purchase.summaryName, 'REMA 1000');
      expect(purchase.shortfall, isNull);
    });

    test('the kinds filter maps to history types in the query', () async {
      final h = InsightsHarness();
      await h.rawHistory.record(
        stockConsumed('c1', ownerA, now.subtract(const Duration(days: 2)), [
          line(milk, 1),
        ]),
      );
      await h.rawHistory.record(
        stockAdded('a1', ownerA, now.subtract(const Duration(days: 3)), [
          line(bread, 1),
        ]),
      );
      await h.rawHistory.record(
        itemBought(
          'b1',
          ownerA,
          now.subtract(const Duration(days: 4)),
          milk,
          1,
        ),
      );

      final feed = await h.api.getActivityFeed(
        ownerA,
        kinds: {ActivityKind.consumed, ActivityKind.bought},
      );

      expect(feed.map((entry) => entry.eventId), ['c1', 'b1']);
      // The Spark-safe read (ADR 0013): one owner-scoped query, with the
      // event types filtered in Dart and no other field constraint.
      expect(h.history.queries, hasLength(1));
      final query = h.history.queries.single;
      expect(query.ownerId, ownerA);
      expect(query.since, isNull);
      expect(query.until, isNull);
      expect(query.limit, isNull);
      expect(query.types, {'stock.consumed', 'list.itemBought'});
    });

    test('since, until, and limit narrow the feed and pass through', () async {
      final h = InsightsHarness();
      final since = now.subtract(const Duration(days: 10));
      final until = now.subtract(const Duration(days: 2));
      for (var i = 1; i <= 4; i++) {
        await h.rawHistory.record(
          stockConsumed('c$i', ownerA, now.subtract(Duration(days: 2 * i)), [
            line(milk, 1),
          ]),
        );
      }

      final feed = await h.api.getActivityFeed(
        ownerA,
        since: since,
        until: until,
        limit: 2,
      );

      // c4 (8 days ago), c3 (6), c2 (4), c1 (2): the window holds c4..c1,
      // and the limit keeps the newest two.
      expect(feed.map((entry) => entry.eventId), ['c1', 'c2']);
      final query = h.history.queries.single;
      expect(query.since, since);
      expect(query.until, until);
      expect(query.limit, 2);
      expect(query.types, isNull);
    });

    test('the feed of one owner never shows another owner', () async {
      final h = InsightsHarness();
      await h.rawHistory.record(
        stockAdded('a-a', ownerA, now.subtract(const Duration(days: 1)), [
          line(milk, 1),
        ]),
      );
      await h.rawHistory.record(
        stockAdded('a-b', ownerB, now.subtract(const Duration(days: 1)), [
          line(bread, 1),
        ]),
      );

      final feed = await h.api.getActivityFeed(ownerA);

      expect(feed.map((entry) => entry.eventId), ['a-a']);
    });
  });

  group('expiring snapshot', () {
    Future<void> stockUp(InsightsHarness h) async {
      await h.inventory.addEntry(
        ownerA,
        product: milk,
        quantity: 2,
        operationId: const OperationId('op-expired-milk'),
        expiryDate: now.subtract(const Duration(days: 1)),
      );
      await h.inventory.addEntry(
        ownerA,
        product: yogurt,
        quantity: 3,
        operationId: const OperationId('op-soon-yogurt'),
        expiryDate: now.add(const Duration(days: 3)),
      );
      await h.inventory.addEntry(
        ownerA,
        product: bread,
        quantity: 4,
        operationId: const OperationId('op-later-bread'),
        expiryDate: now.add(const Duration(days: 10)),
      );
      // Undated stock stays out of the snapshot.
      await h.inventory.addEntry(
        ownerA,
        product: coffee,
        quantity: 5,
        operationId: const OperationId('op-undated-coffee'),
      );
      // A dated entry drained to zero stays out too.
      final drained = await h.inventory.addEntry(
        ownerA,
        product: eggs,
        quantity: 2,
        operationId: const OperationId('op-empty-eggs'),
        expiryDate: now.subtract(const Duration(days: 2)),
      );
      await h.inventory.consumeEntry(
        ownerA,
        drained.id,
        quantity: 2,
        operationId: const OperationId('op-drain-eggs'),
      );
    }

    test('partitions dated in-stock entries, soonest first', () async {
      final h = InsightsHarness();
      await stockUp(h);

      final snapshot = await h.api.getExpiringSnapshot(ownerA);

      expect(snapshot.windowDays, 7);
      expect(snapshot.asOf, now);
      expect(snapshot.expired.map((e) => e.product.productId.value), [
        'p-milk',
      ]);
      expect(snapshot.expiringSoon.map((e) => e.product.productId.value), [
        'p-yogurt',
      ]);
      expect(snapshot.totalUnitsAtRisk, 5);
    });

    test('a wider window reaches further-ahead expiry dates', () async {
      final h = InsightsHarness();
      await stockUp(h);

      final snapshot = await h.api.getExpiringSnapshot(ownerA, windowDays: 14);

      expect(snapshot.windowDays, 14);
      expect(snapshot.expiringSoon.map((e) => e.product.productId.value), [
        'p-yogurt',
        'p-bread',
      ]);
      expect(snapshot.totalUnitsAtRisk, 9);
    });

    test(
      'entries expiring today count as expiring soon, not expired',
      () async {
        final h = InsightsHarness();
        await h.inventory.addEntry(
          ownerA,
          product: yogurt,
          quantity: 1,
          operationId: const OperationId('op-today-yogurt'),
          expiryDate: DateTime.utc(now.year, now.month, now.day, 6),
        );

        final snapshot = await h.api.getExpiringSnapshot(ownerA);

        expect(snapshot.expired, isEmpty);
        expect(snapshot.expiringSoon, hasLength(1));
      },
    );

    test(
      'includes entries expiring later on the final calendar day and excludes the day after',
      () async {
        final h = InsightsHarness();
        await h.inventory.addEntry(
          ownerA,
          product: yogurt,
          quantity: 2,
          operationId: const OperationId('op-day7-yogurt'),
          expiryDate: DateTime.utc(now.year, now.month, now.day + 7, 18),
        );
        await h.inventory.addEntry(
          ownerA,
          product: bread,
          quantity: 1,
          operationId: const OperationId('op-day8-bread'),
          expiryDate: DateTime.utc(now.year, now.month, now.day + 8, 0),
        );

        final snapshot = await h.api.getExpiringSnapshot(ownerA, windowDays: 7);

        expect(snapshot.expiringSoon.map((e) => e.product.productId.value), [
          'p-yogurt',
        ]);
        expect(snapshot.totalUnitsAtRisk, 2);
      },
    );

    test('an owner with no dated stock sees an empty snapshot', () async {
      final h = InsightsHarness();

      final snapshot = await h.api.getExpiringSnapshot(ownerA);

      expect(snapshot.expired, isEmpty);
      expect(snapshot.expiringSoon, isEmpty);
      expect(snapshot.totalUnitsAtRisk, 0);
    });
  });

  group('waste projection', () {
    test('aggregates consumption, discard, and revert shortfall', () async {
      final h = InsightsHarness();
      final since = now.subtract(const Duration(days: 30));
      await h.rawHistory.record(
        stockConsumed('c1', ownerA, now.subtract(const Duration(days: 3)), [
          line(milk, 4),
        ]),
      );
      await h.rawHistory.record(
        stockDiscarded('d1', ownerA, now.subtract(const Duration(days: 2)), [
          line(milk, 2),
        ]),
      );
      await h.rawHistory.record(
        stockDiscarded('d2', ownerA, now.subtract(const Duration(days: 2)), [
          line(bread, 3),
        ]),
      );
      await h.rawHistory.record(
        stockEffectReverted(
          'r1',
          ownerA,
          now.subtract(const Duration(days: 1)),
          shortfall: 2,
        ),
      );
      // Outside the window, on both ends.
      await h.rawHistory.record(
        stockConsumed('c2', ownerA, now.subtract(const Duration(days: 40)), [
          line(milk, 5),
        ]),
      );
      await h.rawHistory.record(
        stockConsumed('c3', ownerA, now.add(const Duration(days: 1)), [
          line(milk, 6),
        ]),
      );

      final waste = await h.api.getWasteProjection(
        ownerA,
        since: since,
        until: now,
      );

      expect(waste.since, since);
      expect(waste.until, now);
      expect(waste.consumedUnits, 4);
      expect(waste.discardedUnits, 5);
      expect(waste.revertedShortfallUnits, 2);
      expect(waste.wasteRatio, closeTo(5 / 9, 1e-9));
      expect(waste.topDiscardedProducts, hasLength(2));
      expect(
        waste.topDiscardedProducts.first.product.productId.value,
        'p-bread',
      );
      expect(waste.topDiscardedProducts.first.discardedUnits, 3);
      expect(waste.topDiscardedProducts.first.consumedUnits, 0);
      expect(waste.topDiscardedProducts[1].product.productId.value, 'p-milk');
      expect(waste.topDiscardedProducts[1].discardedUnits, 2);
      expect(waste.topDiscardedProducts[1].consumedUnits, 4);
      // The Spark-safe read (ADR 0013): one query, types filtered in Dart.
      final query = h.history.queries.single;
      expect(query.ownerId, ownerA);
      expect(query.since, since);
      expect(query.until, now);
      expect(query.types, {
        'stock.consumed',
        'stock.discarded',
        'stock.effectReverted',
      });
    });

    test('a fully reverted consume contributes 0 to consumed units', () async {
      final h = InsightsHarness();
      await h.rawHistory.record(
        stockConsumed('c1', ownerA, now.subtract(const Duration(days: 2)), [
          line(milk, 3),
        ]),
      );
      await h.rawHistory.record(
        stockEffectReverted(
          'r1',
          ownerA,
          now.subtract(const Duration(days: 1)),
          effect: StockEffectKind.consume,
          operationId: 'c1',
        ),
      );

      final waste = await h.api.getWasteProjection(
        ownerA,
        since: now.subtract(const Duration(days: 30)),
        until: now,
      );

      expect(waste.consumedUnits, 0);
      expect(waste.discardedUnits, 0);
    });

    test(
      'a fully reverted discard contributes 0 and drops from top discarded',
      () async {
        final h = InsightsHarness();
        await h.rawHistory.record(
          stockDiscarded('d1', ownerA, now.subtract(const Duration(days: 2)), [
            line(bread, 3),
          ]),
        );
        await h.rawHistory.record(
          stockEffectReverted(
            'r1',
            ownerA,
            now.subtract(const Duration(days: 1)),
            effect: StockEffectKind.discard,
            operationId: 'd1',
          ),
        );

        final waste = await h.api.getWasteProjection(
          ownerA,
          since: now.subtract(const Duration(days: 30)),
          until: now,
        );

        expect(waste.consumedUnits, 0);
        expect(waste.discardedUnits, 0);
        expect(waste.wasteRatio, 0.0);
        expect(waste.topDiscardedProducts, isEmpty);
      },
    );

    test(
      'a partial revert leaves only the unrestored shortfall in totals',
      () async {
        final h = InsightsHarness();
        await h.rawHistory.record(
          stockConsumed('c1', ownerA, now.subtract(const Duration(days: 4)), [
            line(milk, 5),
          ]),
        );
        await h.rawHistory.record(
          stockEffectReverted(
            'rc1',
            ownerA,
            now.subtract(const Duration(days: 3)),
            effect: StockEffectKind.consume,
            operationId: 'c1',
            shortfall: 2,
          ),
        );
        await h.rawHistory.record(
          stockDiscarded('d1', ownerA, now.subtract(const Duration(days: 2)), [
            line(bread, 4),
          ]),
        );
        await h.rawHistory.record(
          stockEffectReverted(
            'rd1',
            ownerA,
            now.subtract(const Duration(days: 1)),
            effect: StockEffectKind.discard,
            operationId: 'd1',
            shortfall: 1,
          ),
        );

        final waste = await h.api.getWasteProjection(
          ownerA,
          since: now.subtract(const Duration(days: 30)),
          until: now,
        );

        expect(waste.consumedUnits, 2);
        expect(waste.discardedUnits, 1);
        expect(waste.revertedShortfallUnits, 3);
        expect(waste.wasteRatio, closeTo(1 / 3, 1e-9));
        expect(waste.topDiscardedProducts, hasLength(1));
        expect(
          waste.topDiscardedProducts.single.product.productId,
          bread.productId,
        );
        expect(waste.topDiscardedProducts.single.discardedUnits, 1);
      },
    );

    test(
      'multi-line partial revert keeps per-product counts equal to shortfall',
      () async {
        final h = InsightsHarness();
        await h.rawHistory.record(
          stockDiscarded('d1', ownerA, now.subtract(const Duration(days: 2)), [
            line(milk, 3),
            line(bread, 2),
          ]),
        );
        await h.rawHistory.record(
          stockEffectReverted(
            'rd1',
            ownerA,
            now.subtract(const Duration(days: 1)),
            effect: StockEffectKind.discard,
            operationId: 'd1',
            shortfall: 2,
          ),
        );

        final waste = await h.api.getWasteProjection(
          ownerA,
          since: now.subtract(const Duration(days: 30)),
          until: now,
        );

        expect(waste.discardedUnits, 2);
        final perProductTotal = waste.topDiscardedProducts.fold<int>(
          0,
          (sum, item) => sum + item.discardedUnits,
        );
        expect(perProductTotal, 2);
      },
    );

    test(
      'unrelated revert ids and mismatched effects leave totals unchanged',
      () async {
        final h = InsightsHarness();
        await h.rawHistory.record(
          stockConsumed('c1', ownerA, now.subtract(const Duration(days: 4)), [
            line(milk, 4),
          ]),
        );
        await h.rawHistory.record(
          stockDiscarded('d1', ownerA, now.subtract(const Duration(days: 3)), [
            line(bread, 3),
          ]),
        );
        await h.rawHistory.record(
          stockEffectReverted(
            'r-unrelated',
            ownerA,
            now.subtract(const Duration(days: 2)),
            effect: StockEffectKind.consume,
            operationId: 'other-op',
          ),
        );
        await h.rawHistory.record(
          stockEffectReverted(
            'r-wrong-effect-consume',
            ownerA,
            now.subtract(const Duration(days: 2)),
            effect: StockEffectKind.discard,
            operationId: 'c1',
          ),
        );
        await h.rawHistory.record(
          stockEffectReverted(
            'r-wrong-effect-add',
            ownerA,
            now.subtract(const Duration(days: 1)),
            effect: StockEffectKind.add,
            operationId: 'd1',
          ),
        );

        final waste = await h.api.getWasteProjection(
          ownerA,
          since: now.subtract(const Duration(days: 30)),
          until: now,
        );

        expect(waste.consumedUnits, 4);
        expect(waste.discardedUnits, 3);
      },
    );

    test('shortfall larger than operation units is clamped', () async {
      final h = InsightsHarness();
      await h.rawHistory.record(
        stockConsumed('c1', ownerA, now.subtract(const Duration(days: 2)), [
          line(milk, 2),
        ]),
      );
      await h.rawHistory.record(
        stockEffectReverted(
          'rc1',
          ownerA,
          now.subtract(const Duration(days: 1)),
          effect: StockEffectKind.consume,
          operationId: 'c1',
          shortfall: 5,
        ),
      );

      final waste = await h.api.getWasteProjection(
        ownerA,
        since: now.subtract(const Duration(days: 30)),
        until: now,
      );

      expect(waste.consumedUnits, 2);
      expect(waste.discardedUnits, 0);
    });

    test('until defaults to now', () async {
      final h = InsightsHarness();
      await h.rawHistory.record(
        stockConsumed('c1', ownerA, now.subtract(const Duration(days: 1)), [
          line(milk, 1),
        ]),
      );

      final waste = await h.api.getWasteProjection(
        ownerA,
        since: now.subtract(const Duration(days: 30)),
      );

      expect(waste.until, now);
      expect(waste.consumedUnits, 1);
    });

    test('nothing used is a ratio of zero, not a division error', () async {
      final h = InsightsHarness();

      final waste = await h.api.getWasteProjection(
        ownerA,
        since: now.subtract(const Duration(days: 30)),
        until: now,
      );

      expect(waste.consumedUnits, 0);
      expect(waste.discardedUnits, 0);
      expect(waste.revertedShortfallUnits, 0);
      expect(waste.wasteRatio, 0.0);
      expect(waste.topDiscardedProducts, isEmpty);
    });

    test(
      'a product only consumed never appears among discarded products',
      () async {
        final h = InsightsHarness();
        await h.rawHistory.record(
          stockConsumed('c1', ownerA, now.subtract(const Duration(days: 1)), [
            line(milk, 3),
          ]),
        );
        await h.rawHistory.record(
          stockDiscarded('d1', ownerA, now.subtract(const Duration(days: 1)), [
            line(bread, 1),
          ]),
        );

        final waste = await h.api.getWasteProjection(
          ownerA,
          since: now.subtract(const Duration(days: 30)),
          until: now,
        );

        expect(
          waste.topDiscardedProducts.map((p) => p.product.productId.value),
          ['p-bread'],
        );
      },
    );
  });

  group('spend projection', () {
    test('totals by currency and store, skipping unusable lines', () async {
      final h = InsightsHarness();
      final since = now.subtract(const Duration(days: 30));
      await h.rawHistory.record(
        purchaseRecorded(
          's1',
          ownerA,
          now.subtract(const Duration(days: 5)),
          items: [purchasedItem(milk, 2, 12.5, 'NOK')],
          store: 'REMA 1000',
        ),
      );
      await h.rawHistory.record(
        purchaseRecorded(
          's2',
          ownerA,
          now.subtract(const Duration(days: 4)),
          items: [purchasedItem(bread, 1, 20.0, 'EUR')],
          store: 'Kiwi',
        ),
      );
      // A purchase whose lines carry no usable price still counts as one.
      await h.rawHistory.record(
        purchaseRecorded(
          's3',
          ownerA,
          now.subtract(const Duration(days: 3)),
          items: [
            purchasedItem(coffee, 1, null, 'NOK'),
            purchasedItem(eggs, 1, -1.5, 'NOK'),
          ],
        ),
      );
      // A purchase without a store counts in the currency totals only.
      await h.rawHistory.record(
        purchaseRecorded(
          's4',
          ownerA,
          now.subtract(const Duration(days: 2)),
          items: [purchasedItem(yogurt, 2, 7.5, 'NOK')],
        ),
      );
      // Outside the window.
      await h.rawHistory.record(
        purchaseRecorded(
          's5',
          ownerA,
          now.subtract(const Duration(days: 40)),
          items: [purchasedItem(milk, 1, 9.0, 'NOK')],
          store: 'REMA 1000',
        ),
      );

      final spend = await h.api.getSpendProjection(
        ownerA,
        since: since,
        until: now,
      );

      expect(spend.since, since);
      expect(spend.until, now);
      expect(spend.observedPurchaseCount, 4);
      expect(spend.totalsByCurrency['NOK'], 40.0);
      expect(spend.totalsByCurrency['EUR'], 20.0);
      expect(spend.totalsByStore['REMA 1000'], {'NOK': 25.0});
      expect(spend.totalsByStore['Kiwi'], {'EUR': 20.0});
      expect(spend.totalsByStore.containsKey(''), isFalse);
      // The Spark-safe read (ADR 0013): one query, types filtered in Dart.
      final query = h.history.queries.single;
      expect(query.ownerId, ownerA);
      expect(query.since, since);
      expect(query.until, now);
      expect(query.types, {'purchase.recorded'});
    });

    test('a purchase with no usable line still counts as observed', () async {
      final h = InsightsHarness();
      await h.rawHistory.record(
        purchaseRecorded(
          's1',
          ownerA,
          now.subtract(const Duration(days: 1)),
          items: [purchasedItem(milk, 1, null, null)],
        ),
      );

      final spend = await h.api.getSpendProjection(
        ownerA,
        since: now.subtract(const Duration(days: 30)),
      );

      expect(spend.observedPurchaseCount, 1);
      expect(spend.totalsByCurrency, isEmpty);
      expect(spend.totalsByStore, isEmpty);
    });

    test('an owner with no purchases spends nothing', () async {
      final h = InsightsHarness();

      final spend = await h.api.getSpendProjection(
        ownerA,
        since: now.subtract(const Duration(days: 30)),
        until: now,
      );

      expect(spend.observedPurchaseCount, 0);
      expect(spend.totalsByCurrency, isEmpty);
      expect(spend.totalsByStore, isEmpty);
    });
  });
}
