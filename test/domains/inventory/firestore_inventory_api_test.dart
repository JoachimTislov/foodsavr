import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_command.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/inventory/src/firestore_inventory_api.dart';
import 'package:foodsavr/platform/events/domain_event_bus.dart';
import 'package:foodsavr/platform/storage/domain_migration_markers.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

import '../rule_gated_firestore.dart';

const owner = OwnerId('owner-1');
const milk = ProductSnapshot(
  productId: ProductId('milk'),
  name: 'Milk',
  barcode: '1234',
  category: 'Dairy',
  unit: 'l',
);
final occurredAt = DateTime.utc(2026, 12, 9);
final expirySoon = DateTime.utc(2026, 12, 15);
final expiryLate = DateTime.utc(2026, 12, 20);

AddStockCommand addStock(String operation, double quantity) => AddStockCommand(
  operationId: OperationId(operation),
  ownerId: owner,
  lines: [StockLine(product: milk, quantity: quantity)],
  occurredAt: occurredAt,
);

/// A bus that records everything published to it.
class RecordingBus implements DomainEventBus {
  final events = <DomainEvent>[];

  @override
  Future<void> publish(DomainEvent event) async => events.add(event);

  @override
  void Function() subscribe(DomainEventHandler handler, {String? name}) =>
      () {};
}

void main() {
  late FakeFirebaseFirestore firestore;
  late RecordingBus bus;

  setUp(() {
    firestore = FakeFirebaseFirestore();
    bus = RecordingBus();
  });

  FirestoreInventoryApi buildApi() => FirestoreInventoryApi(
    firestore,
    eventBus: bus,
    clock: Clock.fixed(DateTime.utc(2026, 12, 9, 12)),
  );

  CollectionReference<Map<String, dynamic>> inventoryOf(String ownerId) =>
      firestore.collection('owners').doc(ownerId).collection('inventory');

  CollectionReference<Map<String, dynamic>> effectsOf() =>
      firestore.collection('owners').doc(owner.value).collection('effects');

  test('applyStock creates one undated entry per product', () async {
    await buildApi().applyStock(addStock('op-1', 4));

    final docs = await inventoryOf(owner.value).get();
    expect(docs.docs, hasLength(1));
    final data = docs.docs.single.data();
    expect(data['id'], 'p_milk');
    expect(data['ownerId'], owner.value);
    expect(data['name'], 'Milk');
    expect(data['quantity'], 4);
    expect(data['schemaVersion'], 1);
    expect(data['catalogId'], 'milk');
    expect(data['createdAt'], isA<Timestamp>());
  });

  test('records the effect in the owner ledger with its entry lines', () async {
    await buildApi().applyStock(addStock('op-1', 4));

    final effect = await effectsOf().doc('op-1').get();
    expect(effect.exists, true);
    expect(effect.data()!['id'], 'op-1');
    expect(effect.data()!['ownerId'], owner.value);
    expect(effect.data()!['operationId'], 'op-1');
    expect(effect.data()!['kind'], 'add');
    expect(effect.data()!['quantity'], 4);
    expect(effect.data()!['appliedAt'], isA<Timestamp>());
    expect(effect.data()!['lines'], [
      {'entryId': 'p_milk', 'productId': 'milk', 'name': 'Milk', 'quantity': 4},
    ]);
    expect(effect.data()!['revertedAt'], isNull);
  });

  test('a second add of the same product fills the same entry', () async {
    final api = buildApi();
    await api.applyStock(addStock('op-1', 4));
    await api.applyStock(addStock('op-2', 3));

    final docs = await inventoryOf(owner.value).get();
    expect(docs.docs, hasLength(1));
    expect(docs.docs.single.data()['quantity'], 7);
  });

  test('rejects fractional quantities before writing', () async {
    await expectLater(
      buildApi().applyStock(addStock('frac-1', 1.5)),
      throwsArgumentError,
    );

    expect((await inventoryOf(owner.value).get()).docs, isEmpty);
    expect((await effectsOf().doc('frac-1').get()).exists, false);
  });

  test(
    'consume takes the soonest expiries first and then the undated pool',
    () async {
      final api = buildApi();
      await api.addEntry(
        owner,
        product: milk,
        quantity: 1,
        operationId: const OperationId('add-undated'),
      );
      await api.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('add-soon'),
        expiryDate: expirySoon,
      );
      await api.addEntry(
        owner,
        product: milk,
        quantity: 3,
        operationId: const OperationId('add-late'),
        expiryDate: expiryLate,
      );

      final consumed = await api.applyStock(
        ConsumeStockCommand(
          operationId: const OperationId('take'),
          ownerId: owner,
          lines: const [StockLine(product: milk, quantity: 4)],
          occurredAt: occurredAt,
        ),
      );
      expect(consumed.entries.single.quantity, 2);

      final docs = await inventoryOf(owner.value).get();
      final byId = {for (final doc in docs.docs) doc.id: doc.data()};
      expect(byId.length, 3);
      final undated = byId.values.singleWhere((d) => d['expiryDate'] == null);
      final soon = byId.values.singleWhere(
        (d) => d['expiryDate'] == expirySoon.toIso8601String(),
      );
      final late = byId.values.singleWhere(
        (d) => d['expiryDate'] == expiryLate.toIso8601String(),
      );
      // Soonest batch empties first (2 -> 0), then late gives 2 (3 -> 1),
      // leaving undated untouched (1).
      expect(soon['quantity'], 0);
      expect(late['quantity'], 1);
      expect(undated['quantity'], 1);
    },
  );

  test(
    'revert marks the effect reverted once and keeps its core fields',
    () async {
      final api = buildApi();
      await api.applyStock(addStock('op-1', 4));

      final reverted = await api.revertEffect(owner, const OperationId('op-1'));
      expect(reverted.reverted, true);
      expect(reverted.shortfall, 0);

      final effect = await effectsOf().doc('op-1').get();
      expect(effect.data()!['revertedAt'], isA<Timestamp>());
      expect(effect.data()!['revertShortfall'], 0);
      expect(effect.data()!['kind'], 'add');
      expect(effect.data()!['quantity'], 4);
      expect(effect.data()!['lines'], [
        {
          'entryId': 'p_milk',
          'productId': 'milk',
          'name': 'Milk',
          'quantity': 4,
        },
      ]);

      final docs = await inventoryOf(owner.value).get();
      expect(docs.docs.single.data()['quantity'], 0);

      final again = await api.revertEffect(owner, const OperationId('op-1'));
      expect(again.reverted, false);
    },
  );

  test(
    'revert rejects malformed ledger lines without marking the effect reverted',
    () async {
      final api = buildApi();
      await api.applyStock(addStock('seed', 4));
      final effectRef = effectsOf().doc('bad-effect');
      await effectRef.set({
        'id': 'bad-effect',
        'ownerId': owner.value,
        'operationId': 'bad-effect',
        'kind': 'add',
        'appliedAt': Timestamp.now(),
        'quantity': 3,
        'lines': [
          {'productId': 'milk', 'quantity': 'three'},
        ],
      });

      await expectLater(
        api.revertEffect(owner, const OperationId('bad-effect')),
        throwsFormatException,
      );

      final effect = await effectRef.get();
      expect(effect.data()!['revertedAt'], isNull);
      expect(
        (await inventoryOf(owner.value).get()).docs.single.data()['quantity'],
        4,
      );
    },
  );

  group('events', () {
    test(
      'applyStock publishes add, consume, and discard, never duplicates',
      () async {
        final api = buildApi();
        await api.applyStock(addStock('evt-add', 4));
        expect(bus.events.single, isA<StockAdded>());
        expect((bus.events.single as StockAdded).operationId.value, 'evt-add');
        bus.events.clear();

        await api.applyStock(addStock('evt-add', 4));
        expect(bus.events, isEmpty);

        await api.applyStock(
          ConsumeStockCommand(
            operationId: const OperationId('evt-take'),
            ownerId: owner,
            lines: const [StockLine(product: milk, quantity: 2)],
            occurredAt: occurredAt,
          ),
        );
        expect(bus.events.single, isA<StockConsumed>());
        expect((bus.events.single as StockConsumed).lines.single.quantity, 2);
        bus.events.clear();

        await api.applyStock(
          DiscardStockCommand(
            operationId: const OperationId('evt-toss'),
            ownerId: owner,
            lines: const [StockLine(product: milk, quantity: 5)],
            occurredAt: occurredAt,
          ),
        );
        // Only the two available units could be discarded.
        expect(bus.events.single, isA<StockDiscarded>());
        expect((bus.events.single as StockDiscarded).lines.single.quantity, 2);
      },
    );

    test(
      'revert publishes the revert once, nothing when nothing reverted',
      () async {
        final api = buildApi();
        await api.applyStock(addStock('revert-evt', 4));
        bus.events.clear();

        expect(
          (await api.revertEffect(
            owner,
            const OperationId('missing'),
          )).reverted,
          false,
        );
        expect(bus.events, isEmpty);

        await api.revertEffect(owner, const OperationId('revert-evt'));
        expect(bus.events.single, isA<StockEffectReverted>());
        final event = bus.events.single as StockEffectReverted;
        expect(event.operationId.value, 'revert-evt');
        expect(event.effect, StockEffectKind.add);
        expect(event.shortfall, 0);
        bus.events.clear();

        await api.revertEffect(owner, const OperationId('revert-evt'));
        expect(bus.events, isEmpty);
      },
    );
  });

  group('entry methods', () {
    test('addEntry creates an independent entry and is idempotent', () async {
      final api = buildApi();
      final entry = await api.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('add-1'),
        expiryDate: expirySoon,
        locationId: 'fridge',
        notes: 'opened',
        tags: const ['dairy'],
      );
      expect(entry.quantity, 2);
      expect(entry.expiryDate, expirySoon);
      expect(entry.locationId, 'fridge');
      expect(entry.notes, 'opened');
      expect(entry.tags, ['dairy']);

      // A second entry of the same product coexists (#712 AC 1).
      final second = await api.addEntry(
        owner,
        product: milk,
        quantity: 3,
        operationId: const OperationId('add-2'),
        expiryDate: expiryLate,
      );
      expect(second.id, isNot(equals(entry.id)));

      final listed = await api.listEntries(owner);
      expect(listed, hasLength(2));

      // The same operation id again reports the first entry and writes
      // nothing.
      final duplicate = await api.addEntry(
        owner,
        product: milk,
        quantity: 9,
        operationId: const OperationId('add-1'),
      );
      expect(duplicate.id, entry.id);
      expect(duplicate.quantity, 2);
      expect((await inventoryOf(owner.value).get()).docs, hasLength(2));
      expect(bus.events.whereType<StockAdded>().length, 2);
    });

    test('discardEntry changes only its own entry (#712 AC 1)', () async {
      final api = buildApi();
      final expired = await api.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('add-expired'),
        expiryDate: expirySoon,
      );
      final fresh = await api.addEntry(
        owner,
        product: milk,
        quantity: 3,
        operationId: const OperationId('add-fresh'),
        expiryDate: expiryLate,
      );

      final outcome = await api.discardEntry(
        owner,
        expired.id,
        quantity: 2,
        operationId: const OperationId('discard-expired'),
      );
      expect(outcome.duplicate, false);
      expect(outcome.entries.single.quantity, 0);
      expect(outcome.entries.single.entryId, expired.id);

      expect((await api.getEntry(owner, expired.id))!.quantity, 0);
      expect((await api.getEntry(owner, fresh.id))!.quantity, 3);

      // The other entry stays operable afterwards.
      final consumed = await api.consumeEntry(
        owner,
        fresh.id,
        quantity: 1,
        operationId: const OperationId('consume-fresh'),
      );
      expect(consumed.entries.single.quantity, 2);
    });

    test(
      'consumeEntry caps at what the entry holds and never goes negative',
      () async {
        final api = buildApi();
        final entry = await api.addEntry(
          owner,
          product: milk,
          quantity: 2,
          operationId: const OperationId('add-1'),
        );

        final consumed = await api.consumeEntry(
          owner,
          entry.id,
          quantity: 5,
          operationId: const OperationId('consume-1'),
        );
        expect(consumed.entries.single.quantity, 0);
        expect((await api.getEntry(owner, entry.id))!.quantity, 0);
      },
    );

    test('consumeEntry on a missing entry throws', () async {
      await expectLater(
        buildApi().consumeEntry(
          owner,
          const InventoryEntryId('nope'),
          quantity: 1,
          operationId: const OperationId('op'),
        ),
        throwsStateError,
      );
    });

    test('deleteEntry removes only that entry', () async {
      final api = buildApi();
      final entry = await api.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('add-1'),
      );
      await api.addEntry(
        owner,
        product: milk,
        quantity: 3,
        operationId: const OperationId('add-2'),
      );

      await api.deleteEntry(owner, entry.id);

      final listed = await api.listEntries(owner);
      expect(listed, hasLength(1));
      expect(listed.single.quantity, 3);
    });

    test('addEntry keeps the estimate state of a dated batch', () async {
      final api = buildApi();
      final registeredAt = DateTime.utc(2026, 12, 9, 8);
      final entry = await api.addEntry(
        owner,
        product: milk,
        quantity: 1,
        operationId: const OperationId('add-est'),
        expiryDate: expirySoon,
        estimated: true,
        estimatedFromHistory: true,
        registeredAt: registeredAt,
      );
      expect(entry.estimated, true);
      expect(entry.estimatedFromHistory, true);
      expect(entry.registeredAt, registeredAt);

      final read = await api.getEntry(owner, entry.id);
      expect(read!.estimated, true);
      expect(read.estimatedFromHistory, true);
      expect(read.registeredAt, registeredAt);

      // A confirmed or undated batch carries no estimate markers.
      final confirmed = await api.addEntry(
        owner,
        product: milk,
        quantity: 1,
        operationId: const OperationId('add-ok'),
        expiryDate: expiryLate,
      );
      expect(confirmed.estimated, false);
      expect(confirmed.estimatedFromHistory, isNull);
    });

    test('setEntryExpiry confirms an estimate on its own entry only', () async {
      final api = buildApi();
      final registeredAt = DateTime.utc(2026, 12, 9, 8);
      final entry = await api.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('add-1'),
        expiryDate: expirySoon,
        estimated: true,
        registeredAt: registeredAt,
      );
      final other = await api.addEntry(
        owner,
        product: milk,
        quantity: 1,
        operationId: const OperationId('add-2'),
        expiryDate: expirySoon,
        estimated: true,
        registeredAt: registeredAt,
      );

      final confirmed = await api.setEntryExpiry(
        owner,
        entry.id,
        expiryDate: expiryLate,
        estimated: false,
      );

      expect(confirmed.expiryDate, expiryLate);
      expect(confirmed.estimated, false);
      expect(confirmed.estimatedFromHistory, isNull);
      // The stored registration time survives a confirmation.
      expect(confirmed.registeredAt, registeredAt);

      // Only the one entry changed (#712 AC 1).
      final untouched = await api.getEntry(owner, other.id);
      expect(untouched!.estimated, true);
      expect(untouched.expiryDate, expirySoon);

      // A stored document read back keeps the confirmed state.
      final read = await api.getEntry(owner, entry.id);
      expect(read!.estimated, false);
      expect(read.expiryDate, expiryLate);
      expect(read.registeredAt, registeredAt);
    });

    test('setEntryExpiry clears the date into an undated batch', () async {
      final api = buildApi();
      final entry = await api.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('add-1'),
        expiryDate: expirySoon,
        estimated: true,
        estimatedFromHistory: true,
      );

      final undated = await api.setEntryExpiry(
        owner,
        entry.id,
        expiryDate: null,
        estimated: false,
      );

      expect(undated.expiryDate, isNull);
      expect(undated.estimated, false);
      expect(undated.estimatedFromHistory, isNull);
      final read = await api.getEntry(owner, entry.id);
      expect(read!.expiryDate, isNull);
    });

    test('setEntryExpiry on a missing entry throws', () async {
      await expectLater(
        buildApi().setEntryExpiry(
          owner,
          const InventoryEntryId('nope'),
          expiryDate: expirySoon,
          estimated: false,
        ),
        throwsStateError,
      );
    });

    test('moveEntry relocates only its own entry', () async {
      final api = buildApi();
      final entry = await api.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('add-1'),
        locationId: 'fridge',
      );
      final other = await api.addEntry(
        owner,
        product: milk,
        quantity: 1,
        operationId: const OperationId('add-2'),
        locationId: 'fridge',
      );

      final moved = await api.moveEntry(owner, entry.id, locationId: 'freezer');
      expect(moved.locationId, 'freezer');
      expect((await api.getEntry(owner, other.id))!.locationId, 'fridge');

      // A null location takes the entry out of every location.
      final unassigned = await api.moveEntry(owner, entry.id, locationId: null);
      expect(unassigned.locationId, isNull);
      final read = await api.getEntry(owner, entry.id);
      expect(read!.locationId, isNull);
    });

    test('moveEntry on a missing entry throws', () async {
      await expectLater(
        buildApi().moveEntry(
          owner,
          const InventoryEntryId('nope'),
          locationId: 'fridge',
        ),
        throwsStateError,
      );
    });

    test(
      'entries survive the underlying product disappearing (#712 AC 2)',
      () async {
        // A legacy catalog document the entry does not depend on.
        await firestore.collection('products').doc('milk').set({
          'id': 'milk',
          'name': 'Milk',
          'userId': owner.value,
        });

        final api = buildApi();
        final entry = await api.addEntry(
          owner,
          product: milk,
          quantity: 2,
          operationId: const OperationId('add-1'),
          expiryDate: expirySoon,
        );

        await firestore.collection('products').doc('milk').delete();

        final read = await api.getEntry(owner, entry.id);
        expect(read, isNotNull);
        expect(read!.product.name, 'Milk');
        expect(read.product.barcode, '1234');
        expect(read.quantity, 2);
        final consumed = await api.consumeEntry(
          owner,
          entry.id,
          quantity: 1,
          operationId: const OperationId('consume-1'),
        );
        expect(consumed.entries.single.quantity, 1);
      },
    );
  });

  group('legacy catalogueId rules fallback (#897)', () {
    test(
      'applyStock, addEntry, and restoreEntry retry with catalogueId when rules reject catalogId',
      () async {
        final gated = RuleGatedFirestore(firestore, (op, path, data) {
          if (op == 'set' &&
              path.startsWith('owners/${owner.value}/inventory/') &&
              data != null &&
              data.containsKey('catalogId')) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
            );
          }
        });
        final store = InMemoryLocalKeyValueStore();
        final scope = store.scopeForOwner(
          DomainMigrationMarkers.ownerScope,
          owner,
        );
        await scope.setBool(DomainMigrationMarkers.catalogPath, true);
        final api = FirestoreInventoryApi(
          gated,
          eventBus: bus,
          clock: Clock.fixed(DateTime.utc(2026, 12, 9, 12)),
          store: store,
        );

        final stockOutcome = await api.applyStock(addStock('op-stock-1', 3));
        expect(stockOutcome.entries.single.quantity, 3);
        expect(
          await scope.getBool(DomainMigrationMarkers.catalogPath),
          isFalse,
        );

        final undatedDoc = await inventoryOf(owner.value).doc('p_milk').get();
        expect(undatedDoc.exists, isTrue);
        expect(undatedDoc.data()!['catalogueId'], 'milk');
        expect(undatedDoc.data()!.containsKey('catalogId'), isFalse);

        final addedEvents = bus.events.whereType<StockAdded>().toList();
        expect(addedEvents, hasLength(1));
        expect(addedEvents.single.lines, hasLength(1));
        expect(addedEvents.single.lines.single.quantity, 3);

        final dated = await api.addEntry(
          owner,
          product: milk,
          quantity: 2,
          operationId: const OperationId('op-dated-1'),
          expiryDate: expirySoon,
        );
        final datedDoc = await inventoryOf(
          owner.value,
        ).doc(dated.id.value).get();
        expect(datedDoc.data()!['catalogueId'], 'milk');
        expect(datedDoc.data()!.containsKey('catalogId'), isFalse);

        await api.deleteEntry(owner, dated.id);
        final restored = await api.restoreEntry(dated);
        expect(restored.product.productId, const ProductId('milk'));
        final restoredDoc = await inventoryOf(
          owner.value,
        ).doc(dated.id.value).get();
        expect(restoredDoc.data()!['catalogueId'], 'milk');
        expect(restoredDoc.data()!.containsKey('catalogId'), isFalse);
      },
    );

    test(
      'rethrows permission-denied when both catalogId and catalogueId are rejected',
      () async {
        final gated = RuleGatedFirestore(firestore, (op, path, data) {
          if (op == 'set' &&
              path.startsWith('owners/${owner.value}/inventory/')) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
            );
          }
        });
        final api = FirestoreInventoryApi(
          gated,
          eventBus: bus,
          clock: Clock.fixed(DateTime.utc(2026, 12, 9, 12)),
        );

        await expectLater(
          api.applyStock(addStock('op-denied', 1)),
          throwsA(
            isA<FirebaseException>().having(
              (e) => e.code,
              'code',
              'permission-denied',
            ),
          ),
        );
      },
    );

    test(
      'rethrows non-permission errors without retrying with catalogueId',
      () async {
        var legacyAttempted = false;
        final gated = RuleGatedFirestore(firestore, (op, path, data) {
          if (data != null && data.containsKey('catalogueId')) {
            legacyAttempted = true;
          }
          if (op == 'set' &&
              path.startsWith('owners/${owner.value}/inventory/')) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'unavailable',
            );
          }
        });
        final api = FirestoreInventoryApi(
          gated,
          eventBus: bus,
          clock: Clock.fixed(DateTime.utc(2026, 12, 9, 12)),
        );

        await expectLater(
          api.applyStock(addStock('op-unavailable', 1)),
          throwsA(
            isA<FirebaseException>().having(
              (e) => e.code,
              'code',
              'unavailable',
            ),
          ),
        );
        expect(legacyAttempted, isFalse);
        expect((await inventoryOf(owner.value).get()).docs, isEmpty);
      },
    );
  });
}
