import 'package:clock/clock.dart';
import 'package:contracts/domain_event.dart';
import 'package:contracts/domain_lifecycle.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/product_snapshot.dart';
import 'package:contracts/stock_command.dart';
import 'package:contracts/stock_line.dart';
import 'package:domain/events.dart';
import 'package:domain/local.dart';
import 'package:test/test.dart';

void main() {
  const owner = OwnerId('owner-1');
  final now = DateTime.utc(2026, 4, 15, 10);
  final milk = ProductSnapshot(
    productId: const ProductId('milk-1'),
    name: 'Whole Milk',
    category: 'dairy',
    unit: 'L',
  );

  late InMemoryDomainEventBus bus;
  late List<DomainEvent> published;
  late LocalDomainLifecycle lifecycle;
  late LocalInventoryApi inventory;

  setUp(() {
    published = [];
    bus = InMemoryDomainEventBus();
    bus.subscribe((event) async => published.add(event));
    lifecycle = LocalDomainLifecycle();
    inventory = LocalInventoryApi(
      eventBus: bus,
      lifecycle: lifecycle,
      clock: Clock.fixed(now),
    );
  });

  test('addEntry keeps independent batches for the same product', () async {
    final first = await inventory.addEntry(
      owner,
      product: milk,
      quantity: 2,
      operationId: const OperationId('op-1'),
      expiryDate: DateTime.utc(2026, 4, 18),
      locationId: 'fridge',
    );
    final second = await inventory.addEntry(
      owner,
      product: milk,
      quantity: 1,
      operationId: const OperationId('op-2'),
      expiryDate: DateTime.utc(2026, 4, 24),
      locationId: 'garage',
    );

    expect(first.id, isNot(second.id));
    final entries = await inventory.listEntries(owner);
    expect(entries, hasLength(2));
    expect(entries.map((e) => e.quantity), unorderedEquals([2, 1]));

    // Consuming from the first batch leaves the second untouched.
    final consumeOutcome = await inventory.consumeEntry(
      owner,
      first.id,
      quantity: 1,
      operationId: const OperationId('op-3'),
    );
    expect(consumeOutcome.duplicate, isFalse);
    final updatedFirst = await inventory.getEntry(owner, first.id);
    final untouchedSecond = await inventory.getEntry(owner, second.id);
    expect(updatedFirst?.quantity, 1);
    expect(untouchedSecond?.quantity, 1);
  });

  test('applyStock is idempotent by operationId', () async {
    final cmd = AddStockCommand(
      operationId: const OperationId('op-idemp'),
      ownerId: owner,
      occurredAt: now,
      lines: [StockLine(product: milk, quantity: 3)],
    );

    final first = await inventory.applyStock(cmd);
    final second = await inventory.applyStock(cmd);

    expect(first.duplicate, isFalse);
    expect(second.duplicate, isTrue);
    final entries = await inventory.listEntries(owner);
    expect(entries, hasLength(1));
    expect(entries.single.quantity, 3);
    expect(published, hasLength(1));
  });

  test(
    'revertEffect removes added stock and reports partial shortfall',
    () async {
      final added = await inventory.addEntry(
        owner,
        product: milk,
        quantity: 3,
        operationId: const OperationId('op-add'),
      );

      // Consume 2 before reverting the add of 3 -> shortfall of 2 (only 1 left).
      await inventory.consumeEntry(
        owner,
        added.id,
        quantity: 2,
        operationId: const OperationId('op-consume'),
      );

      final outcome = await inventory.revertEffect(
        owner,
        const OperationId('op-add'),
      );
      expect(outcome.reverted, isTrue);
      expect(outcome.shortfall, 2);

      final remaining = await inventory.getEntry(owner, added.id);
      expect(remaining?.quantity, 0);

      // Second revert is a no-op (already reverted).
      final repeat = await inventory.revertEffect(
        owner,
        const OperationId('op-add'),
      );
      expect(repeat.reverted, isFalse);
      expect(repeat.shortfall, 0);
    },
  );

  test(
    'setEntryExpiry, moveEntry, discardEntry, and deleteEntry work',
    () async {
      final entry = await inventory.addEntry(
        owner,
        product: milk,
        quantity: 4,
        operationId: const OperationId('op-init'),
      );

      final dated = await inventory.setEntryExpiry(
        owner,
        entry.id,
        expiryDate: DateTime.utc(2026, 4, 20),
        estimated: true,
      );
      expect(dated.expiryDate, DateTime.utc(2026, 4, 20));
      expect(dated.estimated, isTrue);

      final moved = await inventory.moveEntry(
        owner,
        entry.id,
        locationId: 'freezer',
      );
      expect(moved.locationId, 'freezer');

      final discard = await inventory.discardEntry(
        owner,
        entry.id,
        quantity: 1,
        operationId: const OperationId('op-discard'),
      );
      expect(discard.duplicate, isFalse);
      expect((await inventory.getEntry(owner, entry.id))?.quantity, 3);
      expect(published.last, isA<StockDiscarded>());

      await inventory.deleteEntry(owner, entry.id);
      expect(await inventory.getEntry(owner, entry.id), isNull);
    },
  );

  test('paused domain rejects writes while keeping reads available', () async {
    final entry = await inventory.addEntry(
      owner,
      product: milk,
      quantity: 1,
      operationId: const OperationId('op-before-pause'),
    );

    await lifecycle.setMode('inventory', DomainMode.paused);

    // Reads continue to work while paused.
    expect(await inventory.listEntries(owner), hasLength(1));
    expect(await inventory.getEntry(owner, entry.id), isNotNull);

    // Writes throw DomainPausedException.
    await expectLater(
      () => inventory.addEntry(
        owner,
        product: milk,
        quantity: 1,
        operationId: const OperationId('op-while-paused'),
      ),
      throwsA(
        isA<DomainPausedException>()
            .having((e) => e.domainId, 'domainId', 'inventory')
            .having((e) => e.mode, 'mode', DomainMode.paused),
      ),
    );
  });
}
