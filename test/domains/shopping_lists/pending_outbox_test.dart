import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/domain_lifecycle.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_command.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/inventory/src/firestore_inventory_api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/shopping_lists/api.dart';
import 'package:foodsavr/domains/shopping_lists/src/firestore_shopping_lists_api.dart';
import 'package:foodsavr/domains/shopping_lists/src/pending_outbox.dart';
import 'package:foodsavr/domains/shopping_lists/testing.dart';
import 'package:foodsavr/platform/events/domain_event_bus.dart';
import 'package:foodsavr/platform/lifecycle/domain_lifecycle.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

const owner = OwnerId('owner-1');
const otherOwner = OwnerId('owner-2');
const milk = ProductSnapshot(
  productId: ProductId('milk'),
  name: 'Milk',
  barcode: '1234',
  category: 'Dairy',
);
const milkLine = StockLine(product: milk, quantity: 2);

/// A bus that records everything published to it.
class RecordingBus implements DomainEventBus {
  final events = <DomainEvent>[];

  @override
  Future<void> publish(DomainEvent event) async => events.add(event);

  @override
  void Function() subscribe(DomainEventHandler handler, {String? name}) =>
      () {};
}

/// A controllable [PendingOutboxApi] for the sync task's tests.
class _FakeOutbox implements PendingOutboxApi {
  _FakeOutbox({this.paused = false});

  /// When true, replayPending throws as a paused inventory would.
  bool paused;

  /// The owners whose replay was asked for, in call order.
  final replayedOwners = <OwnerId>[];

  /// The owner's queued operations, mutable by the fake's replay.
  final Map<String, List<PendingBuyOperation>> pending = {};

  @override
  Future<List<PendingBuyOperation>> listPending(OwnerId ownerId) async =>
      List.of(pending[ownerId.value] ?? const []);

  @override
  Future<int> replayPending(OwnerId ownerId) async {
    replayedOwners.add(ownerId);
    if (paused) {
      throw const DomainPausedException(
        domainId: 'inventory',
        mode: DomainMode.paused,
      );
    }
    final count = pending[ownerId.value]?.length ?? 0;
    pending[ownerId.value] = [];
    return count;
  }

  void queue(PendingBuyOperation operation) =>
      pending.putIfAbsent(operation.ownerId.value, () => []).add(operation);
}

void main() {
  late FakeFirebaseFirestore firestore;
  late LocalDomainLifecycle lifecycle;
  late PendingOutboxTracker tracker;
  late RecordingBus bus;
  late FirestoreInventoryApi inventory;
  late FirestoreShoppingListsApi shopping;

  setUp(() async {
    firestore = FakeFirebaseFirestore();
    lifecycle = LocalDomainLifecycle(InMemoryLocalKeyValueStore());
    tracker = PendingOutboxTracker();
    bus = RecordingBus();
    inventory = FirestoreInventoryApi(
      firestore,
      eventBus: bus,
      lifecycle: lifecycle,
    );
    shopping = FirestoreShoppingListsApi(
      firestore,
      inventory,
      eventBus: bus,
      lifecycle: lifecycle,
      outboxTracker: tracker,
    );
  });

  Future<ShoppingListEntry> addMilkEntry({int quantity = 2}) => shopping
      .addEntry(owner, listId: 'list-1', product: milk, quantity: quantity);

  Future<OperationId> seedQueuedBuy(
    ShoppingListEntry entry, {
    OwnerId ownerId = owner,
  }) async {
    final operation =
        entry.pendingOperationId ?? OperationId('buy:${entry.id.value}');
    await firestore
        .collection('owners')
        .doc(ownerId.value)
        .collection('pending')
        .doc(operation.value)
        .set(
          pendingOperationDoc(
            operationId: operation,
            ownerId: ownerId,
            listEntryId: entry.id,
            lines: [
              StockLine(
                product: entry.product,
                quantity: entry.quantity.toDouble(),
              ),
            ],
          ),
        );
    await shopping.updateEntry(
      ShoppingListEntry(
        id: entry.id,
        ownerId: entry.ownerId,
        listId: entry.listId,
        product: entry.product,
        quantity: entry.quantity,
        checked: true,
        notes: entry.notes,
        pendingOperationId: operation,
        boughtAt: entry.boughtAt,
        legacyProductId: entry.legacyProductId,
        legacyTextItemId: entry.legacyTextItemId,
        createdAt: entry.createdAt,
        updatedAt: entry.updatedAt,
      ),
    );
    tracker.track(ownerId);
    return operation;
  }

  Future<Map<String, dynamic>?> pendingDoc(OperationId operationId) => firestore
      .collection('owners')
      .doc(owner.value)
      .collection('pending')
      .doc(operationId.value)
      .get()
      .then((doc) => doc.data());

  group('paused inventory', () {
    test('inventory reads work while mutating commands are rejected', () async {
      await lifecycle.setMode('inventory', DomainMode.paused);

      // Reads keep working: inventoryData is never switched off (ADR 0008).
      expect(await inventory.listEntries(owner), isEmpty);
      expect(
        await inventory.getEntry(owner, const InventoryEntryId('e1')),
        isNull,
      );

      // Every mutating command is rejected with the pause.
      expect(
        () => inventory.applyStock(
          AddStockCommand(
            operationId: const OperationId('op-1'),
            ownerId: owner,
            lines: [milkLine],
            occurredAt: DateTime.utc(2026, 12, 10),
          ),
        ),
        throwsA(isA<DomainPausedException>()),
      );
      expect(
        () => inventory.revertEffect(owner, const OperationId('op-1')),
        throwsA(isA<DomainPausedException>()),
      );
      expect(
        () => inventory.addEntry(
          owner,
          product: milk,
          quantity: 1,
          operationId: const OperationId('op-2'),
        ),
        throwsA(isA<DomainPausedException>()),
      );
      expect(
        () => inventory.consumeEntry(
          owner,
          const InventoryEntryId('e1'),
          quantity: 1,
          operationId: const OperationId('op-3'),
        ),
        throwsA(isA<DomainPausedException>()),
      );
      expect(
        () => inventory.discardEntry(
          owner,
          const InventoryEntryId('e1'),
          quantity: 1,
          operationId: const OperationId('op-4'),
        ),
        throwsA(isA<DomainPausedException>()),
      );
      expect(
        () => inventory.deleteEntry(owner, const InventoryEntryId('e1')),
        throwsA(isA<DomainPausedException>()),
      );
    });
  });

  group('resumed inventory', () {
    test('replayPending applies the queued buy exactly once (D8)', () async {
      final entry = await addMilkEntry(quantity: 2);
      await lifecycle.setMode('inventory', DomainMode.paused);
      final operation = await seedQueuedBuy(entry);

      await lifecycle.setMode('inventory', DomainMode.active);
      final replayed = await shopping.replayPending(owner);

      expect(replayed, 1);
      // Exactly one inventory entry, one delete, one event.
      final entries = await inventory.listEntries(owner);
      expect(entries.single.quantity, 2);
      expect(await pendingDoc(operation), isNull);
      expect(bus.events.whereType<ItemBought>(), hasLength(1));
      final bought = bus.events.whereType<ItemBought>().single;
      expect(bought.eventId, operation.value);
      expect(bought.listEntryId, entry.id);
      expect(bought.line, milkLine);
      // The buy is complete on the entry too.
      final read = await shopping.getEntry(owner, entry.id);
      expect(read!.boughtAt, isNotNull);
      expect(read.checked, isTrue);

      // The second replay is a no-op: nothing is queued anymore.
      expect(await shopping.replayPending(owner), 0);
      expect(await inventory.listEntries(owner), hasLength(1));
      expect(bus.events.whereType<ItemBought>(), hasLength(1));
    });

    test('replayPending consumes a duplicate without publishing', () async {
      final entry = await addMilkEntry();
      await lifecycle.setMode('inventory', DomainMode.paused);
      final operation = await seedQueuedBuy(entry);

      // The effect applied out-of-band (another device or the 3.5s retry)
      // before the replay ran.
      await lifecycle.setMode('inventory', DomainMode.active);
      await inventory.applyStock(
        AddStockCommand(
          operationId: operation,
          ownerId: owner,
          lines: [milkLine],
          occurredAt: DateTime.utc(2026, 12, 10),
        ),
      );

      final replayed = await shopping.replayPending(owner);
      expect(replayed, 1);
      expect(await pendingDoc(operation), isNull);
      expect(bus.events.whereType<ItemBought>(), isEmpty);
      final entries = await inventory.listEntries(owner);
      expect(entries.single.quantity, 2);
    });

    test(
      'replayPending stops cleanly while inventory is still paused',
      () async {
        final entry = await addMilkEntry();
        await lifecycle.setMode('inventory', DomainMode.paused);
        final operation = await seedQueuedBuy(entry);

        // Still paused: nothing applies, nothing throws.
        expect(await shopping.replayPending(owner), 0);
        expect(await pendingDoc(operation), isNotNull);
        expect(await inventory.listEntries(owner), isEmpty);

        // And the queued buy applies once inventory resumes.
        await lifecycle.setMode('inventory', DomainMode.active);
        expect(await shopping.replayPending(owner), 1);
        expect(await inventory.listEntries(owner), isNotEmpty);
      },
    );

    test('replayPending applies only its own owner\'s queue', () async {
      final entry = await addMilkEntry();
      await lifecycle.setMode('inventory', DomainMode.paused);
      await seedQueuedBuy(entry);
      await seedQueuedBuy(entry);

      final otherEntry = await shopping.addEntry(
        otherOwner,
        listId: 'list-1',
        product: milk,
      );
      await seedQueuedBuy(otherEntry, ownerId: otherOwner);

      await lifecycle.setMode('inventory', DomainMode.active);
      expect(await shopping.replayPending(owner), 1);
      expect((await shopping.listPending(owner)), isEmpty);
      expect((await shopping.listPending(otherOwner)), isNotEmpty);
    });
  });

  group('FakeShoppingListsApi mirrors the outbox', () {
    test('a paused inventory queues the buy exactly like Firestore', () async {
      final fakeInventory = FakeInventoryApi(lifecycle: lifecycle);
      final fake = FakeShoppingListsApi(
        inventory: fakeInventory,
        eventBus: bus,
        lifecycle: lifecycle,
      );
      final entry = await fake.addEntry(
        owner,
        listId: 'list-1',
        product: milk,
        quantity: 2,
      );
      await lifecycle.setMode('inventory', DomainMode.paused);

      final bought = await fake.markBought(owner, entry.id);
      expect(bought.queued, isTrue);
      expect(bought.stockOutcome, isNull);
      expect(bought.duplicate, isFalse);
      expect(bought.entry.checked, isTrue);

      final pending = await fake.listPending(owner);
      expect(pending, hasLength(1));
      expect(pending.single.listEntryId, entry.id);
      expect(pending.single.lines, [milkLine]);
      expect(fakeInventory.stockOf(const ProductId('milk')), 0);
      expect(fake.publishedEvents.whereType<ItemBought>(), isEmpty);
      expect(fake.publishedEvents.whereType<ItemBuyRejected>(), isEmpty);

      final retry = await fake.markBought(owner, entry.id);
      expect(retry.queued, isTrue);
      expect(retry.duplicate, isTrue);
      expect(await fake.listPending(owner), hasLength(1));

      // Unchecking cancels; resuming applies nothing.
      final reverted = await fake.revertBuy(owner, entry.id);
      expect(reverted.reverted, isTrue);
      expect(await fake.listPending(owner), isEmpty);
      await lifecycle.setMode('inventory', DomainMode.active);
      expect(await fake.replayPending(owner), 0);
      expect(fakeInventory.stockOf(const ProductId('milk')), 0);

      // And the full cycle queues, resumes, and applies once.
      await lifecycle.setMode('inventory', DomainMode.paused);
      await fake.markBought(owner, entry.id);
      await lifecycle.setMode('inventory', DomainMode.active);
      expect(await fake.replayPending(owner), 1);
      expect(fakeInventory.stockOf(const ProductId('milk')), 2);
      expect(fake.publishedEvents.whereType<ItemBought>(), hasLength(1));
      expect(await fake.replayPending(owner), 0);
    });
  });

  group('PendingOutboxSyncTask', () {
    test('skips cleanly when no owner is tracked', () async {
      final task = PendingOutboxSyncTask(_FakeOutbox(), PendingOutboxTracker());

      expect(task.id, 'shopping_lists_pending');
      expect(task.hasPendingWork, isFalse);
      await task.sync();
    });

    test('replays tracked owners and untracks the drained ones', () async {
      final outbox = _FakeOutbox();
      outbox.queue(
        const PendingBuyOperation(
          operationId: OperationId('buy:e1'),
          ownerId: owner,
          listEntryId: ListEntryId('e1'),
          lines: [milkLine],
        ),
      );
      final tracker = PendingOutboxTracker()..track(owner);
      final task = PendingOutboxSyncTask(outbox, tracker);

      expect(task.hasPendingWork, isTrue);
      await task.sync();

      expect(outbox.replayedOwners, [owner]);
      expect(tracker.hasTrackedOwners, isFalse);
      expect(task.hasPendingWork, isFalse);
    });

    test('a still-paused inventory keeps the owner tracked', () async {
      final outbox = _FakeOutbox(paused: true)
        ..queue(
          const PendingBuyOperation(
            operationId: OperationId('buy:e1'),
            ownerId: owner,
            listEntryId: ListEntryId('e1'),
            lines: [milkLine],
          ),
        );
      final tracker = PendingOutboxTracker()..track(owner);
      final task = PendingOutboxSyncTask(outbox, tracker);

      await task.sync();

      expect(outbox.replayedOwners, [owner]);
      expect(tracker.hasTrackedOwners, isTrue);

      // The next run, after the resume, drains the outbox.
      outbox.paused = false;
      await task.sync();
      expect(tracker.hasTrackedOwners, isFalse);
    });
  });
}
