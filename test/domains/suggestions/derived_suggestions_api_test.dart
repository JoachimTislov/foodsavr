import 'dart:async';

import 'package:clock/clock.dart' as clock;
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_command.dart';
import 'package:foodsavr/domains/catalogue/testing.dart';
import 'package:foodsavr/domains/history/api.dart';
import 'package:foodsavr/domains/history/src/history_event_subscriber.dart';
import 'package:foodsavr/domains/history/testing.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/suggestions/api.dart';
import 'package:foodsavr/domains/suggestions/src/derived_suggestions_api.dart';
import 'package:foodsavr/domains/suggestions/testing.dart';
import 'package:foodsavr/platform/events/domain_event_bus.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

import 'helpers.dart';

void main() {
  group('smart shopping suggestions', () {
    test(
      'a depleted product is suggested again, with its buy quantity',
      () async {
        final h = SuggestionsHarness();
        await h.rawHistory.record(
          stockAdded('a-milk', ownerA, now.subtract(const Duration(days: 10)), [
            line(milk, 2),
          ]),
        );
        await h.rawHistory.record(
          stockConsumed(
            'c-milk',
            ownerA,
            now.subtract(const Duration(days: 1)),
            [line(milk, 2)],
          ),
        );
        await h.rawHistory.record(
          stockAdded('a-bread', ownerA, now.subtract(const Duration(days: 9)), [
            line(bread, 1),
          ]),
        );
        await h.rawHistory.record(
          stockConsumed(
            'c-bread',
            ownerA,
            now.subtract(const Duration(days: 5)),
            [line(bread, 1)],
          ),
        );

        final suggestions = await h.api.getShoppingSuggestions(ownerA);

        expect(suggestions.map((s) => s.product.productId.value), [
          'p-milk',
          'p-bread',
        ]);
        final milkSuggestion = suggestions.first;
        expect(milkSuggestion.reason, ShoppingSuggestionReason.depleted);
        expect(milkSuggestion.suggestedQuantity, 2);
        expect(
          milkSuggestion.lastConsumedAt,
          now.subtract(const Duration(days: 1)),
        );
        // One buy teaches no interval.
        expect(milkSuggestion.averageIntervalDays, isNull);
        expect(suggestions[1].reason, ShoppingSuggestionReason.depleted);
      },
    );

    test(
      'a product still in stock is not suggested until it runs out',
      () async {
        final h = SuggestionsHarness();
        await h.rawHistory.record(
          stockAdded('a-milk', ownerA, now.subtract(const Duration(days: 2)), [
            line(milk, 2),
          ]),
        );
        await h.inventory.addEntry(
          ownerA,
          product: milk,
          quantity: 2,
          operationId: const OperationId('op-stock-milk'),
        );

        expect(await h.api.getShoppingSuggestions(ownerA), isEmpty);
      },
    );

    test(
      'a zero-quantity entry that history never saw is not suggested',
      () async {
        final h = SuggestionsHarness();
        final entry = await h.inventory.addEntry(
          ownerA,
          product: milk,
          quantity: 2,
          operationId: const OperationId('op-empty-milk'),
        );
        await h.inventory.consumeEntry(
          ownerA,
          entry.id,
          quantity: 2,
          operationId: const OperationId('op-drain-milk'),
        );

        expect(await h.api.getShoppingSuggestions(ownerA), isEmpty);
      },
    );

    test(
      'stock that expires within the window is suggested as expiringSoon',
      () async {
        final h = SuggestionsHarness();
        await h.rawHistory.record(
          stockAdded(
            'a-yogurt',
            ownerA,
            now.subtract(const Duration(days: 2)),
            [line(yogurt, 5)],
          ),
        );
        await h.inventory.addEntry(
          ownerA,
          product: yogurt,
          quantity: 5,
          operationId: const OperationId('op-soon-yogurt'),
          expiryDate: now.add(const Duration(days: 3)),
        );
        // Long-dated stock of another product stays quiet.
        await h.inventory.addEntry(
          ownerA,
          product: bread,
          quantity: 4,
          operationId: const OperationId('op-later-bread'),
          expiryDate: now.add(const Duration(days: 30)),
        );

        final suggestions = await h.api.getShoppingSuggestions(ownerA);

        expect(suggestions, hasLength(1));
        expect(
          suggestions.single.reason,
          ShoppingSuggestionReason.expiringSoon,
        );
        expect(suggestions.single.suggestedQuantity, 1);
        expect(suggestions.single.product.productId.value, 'p-yogurt');
      },
    );

    test('already-expired stock is not a shopping suggestion', () async {
      final h = SuggestionsHarness();
      await h.inventory.addEntry(
        ownerA,
        product: yogurt,
        quantity: 5,
        operationId: const OperationId('op-expired-yogurt'),
        expiryDate: now.subtract(const Duration(days: 1)),
      );

      expect(await h.api.getShoppingSuggestions(ownerA), isEmpty);
    });

    test('a repeatedly bought product is suggested on its interval', () async {
      final h = SuggestionsHarness();
      for (var i = 0; i < 3; i++) {
        await h.rawHistory.record(
          itemBought(
            'b-coffee-$i',
            ownerA,
            now.subtract(Duration(days: 10 - 3 * i)),
            coffee,
            1,
          ),
        );
      }
      await h.inventory.addEntry(
        ownerA,
        product: coffee,
        quantity: 3,
        operationId: const OperationId('op-stock-coffee'),
      );

      final suggestions = await h.api.getShoppingSuggestions(ownerA);

      expect(suggestions, hasLength(1));
      expect(
        suggestions.single.reason,
        ShoppingSuggestionReason.frequentPurchase,
      );
      expect(suggestions.single.averageIntervalDays, 3);
      expect(suggestions.single.suggestedQuantity, 1);
    });

    test('the personal catalogue enriches name and category', () async {
      final h = SuggestionsHarness();
      h.addCatalogueEntry(
        'owner-a',
        'p-milk',
        'Whole milk',
        category: 'Dairy',
        unit: 'l',
      );
      await h.rawHistory.record(
        stockAdded('a-milk', ownerA, now.subtract(const Duration(days: 3)), [
          line(milk, 1),
        ]),
      );
      await h.rawHistory.record(
        stockConsumed('c-milk', ownerA, now.subtract(const Duration(days: 1)), [
          line(milk, 1),
        ]),
      );

      final suggestions = await h.api.getShoppingSuggestions(ownerA);

      expect(suggestions.single.product.name, 'Whole milk');
      expect(suggestions.single.product.category, 'Dairy');
      expect(suggestions.single.product.unit, 'l');
    });

    test('limit caps the result to the top-ranked products', () async {
      final h = SuggestionsHarness();
      const products = [milk, bread, coffee];
      for (var i = 0; i < products.length; i++) {
        await h.rawHistory.record(
          stockAdded('a-$i', ownerA, now.subtract(const Duration(days: 8)), [
            line(products[i], 1),
          ]),
        );
        await h.rawHistory.record(
          stockConsumed('c-$i', ownerA, now.subtract(Duration(days: 8 - i)), [
            line(products[i], 1),
          ]),
        );
      }

      final suggestions = await h.api.getShoppingSuggestions(ownerA, limit: 2);

      expect(suggestions, hasLength(2));
      // Coffee was consumed most recently, so it ranks first; a same-score
      // tie would break by name.
      expect(suggestions.first.product.productId.value, 'p-coffee');
    });

    test('a warm cache serves the read; refresh rebuilds it', () async {
      final h = SuggestionsHarness();
      await h.rawHistory.record(
        stockAdded('a-milk', ownerA, now.subtract(const Duration(days: 3)), [
          line(milk, 1),
        ]),
      );
      await h.rawHistory.record(
        stockConsumed('c-milk', ownerA, now.subtract(const Duration(days: 1)), [
          line(milk, 1),
        ]),
      );

      final first = await h.api.getShoppingSuggestions(ownerA);
      expect(first.map((s) => s.product.productId.value), ['p-milk']);
      expect(h.history.queries, hasLength(1));

      // A later event changes nothing while the cache is warm.
      await h.rawHistory.record(
        stockAdded('a-eggs', ownerA, now.subtract(const Duration(days: 2)), [
          line(eggs, 6),
        ]),
      );
      await h.rawHistory.record(
        stockConsumed('c-eggs', ownerA, now.subtract(const Duration(days: 1)), [
          line(eggs, 6),
        ]),
      );
      final cached = await h.api.getShoppingSuggestions(ownerA);
      expect(h.history.queries, hasLength(1));
      expect(cached.map((s) => s.product.productId.value), ['p-milk']);

      final refreshed = await h.api.getShoppingSuggestions(
        ownerA,
        refresh: true,
      );
      expect(h.history.queries, hasLength(2));
      expect(
        refreshed.map((s) => s.product.productId.value),
        allOf(contains('p-milk'), contains('p-eggs')),
      );
    });

    test(
      'invalidateCache clears one owner and leaves another untouched',
      () async {
        final h = SuggestionsHarness();
        await h.rawHistory.record(
          stockAdded('a-milk', ownerA, now.subtract(const Duration(days: 3)), [
            line(milk, 1),
          ]),
        );
        await h.rawHistory.record(
          stockConsumed(
            'c-milk',
            ownerA,
            now.subtract(const Duration(days: 1)),
            [line(milk, 1)],
          ),
        );
        await h.rawHistory.record(
          stockAdded('a-bread', ownerB, now.subtract(const Duration(days: 3)), [
            line(bread, 1),
          ]),
        );
        await h.rawHistory.record(
          stockConsumed(
            'c-bread',
            ownerB,
            now.subtract(const Duration(days: 1)),
            [line(bread, 1)],
          ),
        );
        await h.api.getShoppingSuggestions(ownerA);
        await h.api.getShoppingSuggestions(ownerB);
        expect(h.history.queries, hasLength(2));
        expect(
          await h.store.keysWithPrefix('owner:owner-a:suggestions:'),
          isNotEmpty,
        );
        expect(
          await h.store.keysWithPrefix('owner:owner-b:suggestions:'),
          isNotEmpty,
        );

        await h.api.invalidateCache(ownerA);

        expect(
          await h.store.keysWithPrefix('owner:owner-a:suggestions:'),
          isEmpty,
        );
        expect(
          await h.store.keysWithPrefix('owner:owner-b:suggestions:'),
          isNotEmpty,
        );
        // Owner B keeps being served from their warm cache.
        final forB = await h.api.getShoppingSuggestions(ownerB);
        expect(h.history.queries, hasLength(2));
        expect(forB.map((s) => s.product.productId.value), ['p-bread']);
        // Owner A rebuilds on the next read.
        final forA = await h.api.getShoppingSuggestions(ownerA);
        expect(h.history.queries, hasLength(3));
        expect(forA.map((s) => s.product.productId.value), ['p-milk']);
      },
    );
  });

  group('learned shelf life', () {
    test(
      'median, min, max, and sample count from add-to-finish pairs',
      () async {
        final h = SuggestionsHarness();
        await h.rawHistory.record(
          stockAdded('a1', ownerA, now.subtract(const Duration(days: 30)), [
            line(milk, 2),
          ]),
        );
        await h.rawHistory.record(
          stockConsumed('c1', ownerA, now.subtract(const Duration(days: 27)), [
            line(milk, 2),
          ]),
        );
        await h.rawHistory.record(
          stockAdded('a2', ownerA, now.subtract(const Duration(days: 20)), [
            line(milk, 1),
          ]),
        );
        await h.rawHistory.record(
          stockConsumed('c2', ownerA, now.subtract(const Duration(days: 14)), [
            line(milk, 1),
          ]),
        );
        await h.rawHistory.record(
          stockAdded('a3', ownerA, now.subtract(const Duration(days: 10)), [
            line(milk, 1),
          ]),
        );
        await h.rawHistory.record(
          stockDiscarded('d3', ownerA, now.subtract(const Duration(days: 5)), [
            line(milk, 1),
          ]),
        );

        final life = await h.api.getLearnedShelfLife(ownerA, milkId);

        expect(life, isNotNull);
        expect(life!.productId, milkId);
        expect(life.medianDays, 5);
        expect(life.sampleCount, 3);
        expect(life.minDays, 3);
        expect(life.maxDays, 6);
        expect(life.updatedAt, now);
      },
    );

    test('an even sample count rounds the median up', () async {
      final h = SuggestionsHarness();
      await h.rawHistory.record(
        stockAdded('a1', ownerA, now.subtract(const Duration(days: 10)), [
          line(milk, 1),
        ]),
      );
      await h.rawHistory.record(
        stockAdded('a2', ownerA, now.subtract(const Duration(days: 6)), [
          line(milk, 1),
        ]),
      );
      await h.rawHistory.record(
        stockConsumed('c1', ownerA, now.subtract(const Duration(days: 2)), [
          line(milk, 1),
        ]),
      );

      final lives = await h.api.listLearnedShelfLives(ownerA);

      expect(lives[milkId]!.medianDays, 6);
      expect(lives[milkId]!.minDays, 4);
      expect(lives[milkId]!.maxDays, 8);
      expect(lives[milkId]!.sampleCount, 2);
    });

    test('a second consumption finds no open batch to pair with', () async {
      final h = SuggestionsHarness();
      await h.rawHistory.record(
        stockAdded('a1', ownerA, now.subtract(const Duration(days: 10)), [
          line(milk, 1),
        ]),
      );
      await h.rawHistory.record(
        stockConsumed('c1', ownerA, now.subtract(const Duration(days: 5)), [
          line(milk, 1),
        ]),
      );
      await h.rawHistory.record(
        stockConsumed('c2', ownerA, now.subtract(const Duration(days: 1)), [
          line(milk, 1),
        ]),
      );

      final life = await h.api.getLearnedShelfLife(ownerA, milkId);

      expect(life, isNotNull);
      expect(life!.sampleCount, 1);
      expect(life.medianDays, 5);
    });

    test('unpairable and unreasonable deltas teach nothing', () async {
      final h = SuggestionsHarness();
      // A consumption that no add precedes.
      await h.rawHistory.record(
        stockConsumed('c0', ownerA, now.subtract(const Duration(days: 30)), [
          line(milk, 1),
        ]),
      );
      // A same-day finish: less than a whole day, not a shelf life.
      await h.rawHistory.record(
        stockAdded(
          'a-same-day',
          ownerA,
          now.subtract(const Duration(days: 2)),
          [line(bread, 1)],
        ),
      );
      await h.rawHistory.record(
        stockConsumed(
          'c-same-day',
          ownerA,
          now.subtract(const Duration(days: 2)).add(const Duration(hours: 12)),
          [line(bread, 1)],
        ),
      );
      // A delta far beyond the bound.
      await h.rawHistory.record(
        stockAdded(
          'a-absurd',
          ownerA,
          now.subtract(const Duration(days: 5000)),
          [line(coffee, 1)],
        ),
      );
      await h.rawHistory.record(
        stockConsumed(
          'c-absurd',
          ownerA,
          now.subtract(const Duration(days: 100)),
          [line(coffee, 1)],
        ),
      );

      expect(await h.api.listLearnedShelfLives(ownerA), isEmpty);
      expect(await h.api.getLearnedShelfLife(ownerA, milkId), isNull);
      expect(await h.api.getLearnedShelfLife(ownerA, breadId), isNull);
    });

    test(
      'the shelf-life cache serves reads and rebuilds when cleared',
      () async {
        final h = SuggestionsHarness();
        await h.rawHistory.record(
          stockAdded('a1', ownerA, now.subtract(const Duration(days: 10)), [
            line(milk, 1),
          ]),
        );
        await h.rawHistory.record(
          stockConsumed('c1', ownerA, now.subtract(const Duration(days: 5)), [
            line(milk, 1),
          ]),
        );

        await h.api.getLearnedShelfLife(ownerA, milkId);
        expect(h.history.queries, hasLength(1));
        // A warm cache answers the list read without another query.
        await h.api.listLearnedShelfLives(ownerA);
        expect(h.history.queries, hasLength(1));
        // An explicit refresh rebuilds.
        await h.api.listLearnedShelfLives(ownerA, refresh: true);
        expect(h.history.queries, hasLength(2));

        // A wiped store costs nothing but a rebuild.
        await h.store.clearAll();
        final rebuilt = await h.api.getLearnedShelfLife(ownerA, milkId);
        expect(h.history.queries, hasLength(3));
        expect(rebuilt!.medianDays, 5);
      },
    );

    test('a corrupt cache is rebuilt, not served', () async {
      final h = SuggestionsHarness();
      await h.store
          .scopeForOwner('suggestions', ownerA)
          .setString('shelfLives', 'not json');
      await h.store
          .scopeForOwner('suggestions', ownerA)
          .setString('shoppingSuggestions', 'not json either');

      final lives = await h.api.listLearnedShelfLives(ownerA);
      final suggestions = await h.api.getShoppingSuggestions(ownerA);

      expect(lives, isEmpty);
      expect(suggestions, isEmpty);
    });
  });

  group('end to end through the event bus', () {
    test(
      'inventory events reach history through the bus and become suggestions',
      () async {
        // The producer never imports history or suggestions: it only holds
        // the bus, and the facts flow through it.
        final rawHistory = FakeHistoryApi();
        final bus = InMemoryDomainEventBus(
          subscribers: [HistoryEventSubscriber(rawHistory)],
        );
        final inventory = FakeInventoryApi(eventBus: bus);
        final api = DerivedSuggestionsApi(
          rawHistory,
          inventory,
          FakeCatalogueApi(),
          InMemoryLocalKeyValueStore(),
          clock: clock.Clock.fixed(now),
        );

        await inventory.applyStock(
          AddStockCommand(
            operationId: const OperationId('op-add-milk'),
            ownerId: ownerA,
            lines: [line(milk, 2)],
            occurredAt: now.subtract(const Duration(days: 3)),
          ),
        );
        await inventory.applyStock(
          ConsumeStockCommand(
            operationId: const OperationId('op-consume-milk'),
            ownerId: ownerA,
            lines: [line(milk, 2)],
            occurredAt: now.subtract(const Duration(days: 1)),
          ),
        );

        expect(rawHistory.recorded, hasLength(2));

        final suggestions = await api.getShoppingSuggestions(ownerA);

        expect(suggestions, hasLength(1));
        expect(suggestions.single.product.productId.value, 'p-milk');
        expect(suggestions.single.reason, ShoppingSuggestionReason.depleted);
        expect(suggestions.single.suggestedQuantity, 2);
      },
    );

    test(
      'keeps newest history snapshot, ignores expired batches, and rejects sub-day expired stock',
      () async {
        final h = SuggestionsHarness();
        // Older event has stale name; newer event has updated name.
        await h.rawHistory.record(
          stockAdded('old-add', ownerA, now.subtract(const Duration(days: 5)), [
            line(
              const ProductSnapshot(productId: ProductId('p-oat'), name: 'Oat'),
              1,
            ),
          ]),
        );
        await h.rawHistory.record(
          stockConsumed(
            'new-consume',
            ownerA,
            now.subtract(const Duration(days: 1)),
            [
              line(
                const ProductSnapshot(
                  productId: ProductId('p-oat'),
                  name: 'Oat Milk',
                ),
                1,
              ),
            ],
          ),
        );
        // Product with an expired batch (-2d) AND a soon-expiring batch (+3d).
        await h.inventory.addEntry(
          ownerA,
          product: milk,
          quantity: 1,
          operationId: const OperationId('op-milk-expired'),
          expiryDate: now.subtract(const Duration(days: 2)),
        );
        await h.inventory.addEntry(
          ownerA,
          product: milk,
          quantity: 1,
          operationId: const OperationId('op-milk-soon'),
          expiryDate: now.add(const Duration(days: 3)),
        );
        // Product whose only batch expired 12 hours ago must NOT trigger expiringSoon.
        await h.inventory.addEntry(
          ownerA,
          product: bread,
          quantity: 1,
          operationId: const OperationId('op-bread-12h-past'),
          expiryDate: now.subtract(const Duration(hours: 12)),
        );

        final suggestions = await h.api.getShoppingSuggestions(ownerA);

        expect(suggestions.map((s) => s.product.productId.value), [
          'p-oat',
          'p-milk',
        ]);
        expect(suggestions.first.product.name, 'Oat Milk');
        expect(suggestions.last.reason, ShoppingSuggestionReason.expiringSoon);
      },
    );

    test(
      'invalidateCache during an in-flight rebuild prevents stale cache persistence',
      () async {
        final rawHistory = FakeHistoryApi();
        await rawHistory.record(
          stockAdded('a1', ownerA, now.subtract(const Duration(days: 3)), [
            line(milk, 1),
          ]),
        );
        await rawHistory.record(
          stockConsumed('c1', ownerA, now.subtract(const Duration(days: 1)), [
            line(milk, 1),
          ]),
        );
        final store = InMemoryLocalKeyValueStore();
        final gate = Completer<void>();
        final slowHistory = _BlockingHistoryApi(rawHistory, gate.future);
        final api = DerivedSuggestionsApi(
          slowHistory,
          FakeInventoryApi(),
          FakeCatalogueApi(),
          store,
          clock: clock.Clock.fixed(now),
        );

        final inFlight = api.getShoppingSuggestions(ownerA);
        await api.invalidateCache(ownerA);
        gate.complete();
        await inFlight;

        final cachedRaw = await store
            .scopeForOwner('suggestions', ownerA)
            .getString('shopping_suggestions');
        expect(cachedRaw, isNull);
      },
    );

    test('FakeSuggestionsApi records listLearnedShelfLives calls', () async {
      final fake = FakeSuggestionsApi();
      await fake.listLearnedShelfLives(ownerA, refresh: true);
      expect(fake.listShelfLifeCalls, [(ownerA, true)]);
    });
  });
}

class _BlockingHistoryApi implements HistoryApi {
  _BlockingHistoryApi(this._inner, this._gate);

  final HistoryApi _inner;
  final Future<void> _gate;

  @override
  Future<void> record(DomainEvent event) => _inner.record(event);

  @override
  Future<List<DomainEvent>> query(HistoryQuery query) async {
    await _gate;
    return _inner.query(query);
  }

  @override
  Future<bool> isPurchaseCaptureEnabled(OwnerId ownerId) =>
      _inner.isPurchaseCaptureEnabled(ownerId);

  @override
  Future<void> setPurchaseCaptureEnabled(OwnerId ownerId, bool enabled) =>
      _inner.setPurchaseCaptureEnabled(ownerId, enabled);
}
