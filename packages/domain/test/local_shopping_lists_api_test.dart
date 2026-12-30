import 'package:clock/clock.dart';
import 'package:contracts/domain_lifecycle.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/product_snapshot.dart';
import 'package:domain/events.dart';
import 'package:domain/history.dart';
import 'package:domain/local.dart';
import 'package:test/test.dart';

void main() {
  const owner = OwnerId('owner-1');
  final coffee = ProductSnapshot(
    productId: const ProductId('coffee-1'),
    name: 'Filter Coffee',
    category: 'beverages',
    unit: 'bag',
  );

  late LocalDomainLifecycle lifecycle;
  late LocalHistoryApi history;
  late InMemoryDomainEventBus bus;
  late LocalInventoryApi inventory;
  late LocalShoppingListsApi shopping;

  setUp(() {
    final fixedClock = Clock.fixed(DateTime.utc(2026, 4, 15, 12));
    lifecycle = LocalDomainLifecycle();
    history = LocalHistoryApi();
    bus = InMemoryDomainEventBus(
      subscribers: [HistoryEventSubscriber(history)],
    );
    inventory = LocalInventoryApi(
      eventBus: bus,
      lifecycle: lifecycle,
      clock: fixedClock,
    );
    shopping = LocalShoppingListsApi(
      inventory: inventory,
      eventBus: bus,
      lifecycle: lifecycle,
      clock: fixedClock,
    );
  });

  test(
    'markBought adds stock to inventory, records history, and revertBuy undoes it',
    () async {
      final item = await shopping.addEntry(
        owner,
        listId: 'default',
        product: coffee,
        quantity: 2,
        notes: 'Whole bean',
      );
      expect(item.checked, isFalse);

      final buyResult = await shopping.markBought(owner, item.id);
      expect(buyResult.duplicate, isFalse);
      expect(buyResult.queued, isFalse);
      expect(buyResult.entry.checked, isTrue);
      expect(buyResult.stockOutcome, isNotNull);

      final bought = await shopping.getEntry(owner, item.id);
      expect(bought?.checked, isTrue);
      expect(bought?.pendingOperationId, isNotNull);

      final stock = await inventory.listEntries(owner);
      expect(stock, hasLength(1));
      expect(stock.single.product.name, 'Filter Coffee');
      expect(stock.single.quantity, 2);

      final events = await history.query(
        HistoryQuery(
          ownerId: owner,
          since: DateTime.utc(2026, 4, 1),
          until: DateTime.utc(2026, 5, 1),
        ),
      );
      expect(events, isNotEmpty);

      final revertResult = await shopping.revertBuy(owner, item.id);
      expect(revertResult.reverted, isTrue);
      expect(revertResult.shortfall, 0);
      final revertedEntry = await shopping.getEntry(owner, item.id);
      expect(revertedEntry?.checked, isFalse);

      final stockAfterRevert = await inventory.listEntries(owner);
      expect(stockAfterRevert.single.quantity, 0);
    },
  );

  test(
    'paused inventory queues buy in outbox and replayPending flushes on resume',
    () async {
      final item = await shopping.addFreeTextEntry(
        owner,
        listId: 'default',
        name: 'Oat milk',
        quantity: 3,
      );

      await lifecycle.setMode('inventory', DomainMode.paused);

      final buyResult = await shopping.markBought(owner, item.id);
      expect(buyResult.queued, isTrue);
      expect(buyResult.stockOutcome, isNull);
      expect(await inventory.listEntries(owner), isEmpty);
      expect(await shopping.listPending(owner), hasLength(1));

      // Resume inventory and replay the pending outbox.
      await lifecycle.setMode('inventory', DomainMode.active);
      final replayed = await shopping.replayPending(owner);
      expect(replayed, 1);
      expect(await shopping.listPending(owner), isEmpty);

      final stock = await inventory.listEntries(owner);
      expect(stock, hasLength(1));
      expect(stock.single.product.name, 'Oat milk');
      expect(stock.single.quantity, 3);
    },
  );
}
