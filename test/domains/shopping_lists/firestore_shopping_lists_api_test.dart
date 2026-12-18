import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_command.dart';
import 'package:foodsavr/contracts/stock_outcome.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/src/firestore_inventory_api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/shopping_lists/api.dart';
import 'package:foodsavr/domains/shopping_lists/testing.dart';
import 'package:foodsavr/domains/shopping_lists/src/firestore_shopping_lists_api.dart';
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
);
final expirySoon = DateTime.utc(2026, 12, 15);
final expiryLate = DateTime.utc(2026, 12, 20);

/// A bus that records everything published to it.
class RecordingBus implements DomainEventBus {
  final events = <DomainEvent>[];

  @override
  Future<void> publish(DomainEvent event) async => events.add(event);

  @override
  void Function() subscribe(DomainEventHandler handler, {String? name}) =>
      () {};
}

/// An inventory that rejects every command, to exercise the rejection path.
class RejectingInventoryApi implements InventoryApi {
  const RejectingInventoryApi();

  @override
  Future<StockOutcome> applyStock(StockCommand command) async {
    throw FileSystemException('inventory paused');
  }

  @override
  Future<RevertOutcome> revertEffect(
    OwnerId ownerId,
    OperationId operationId,
  ) async => RevertOutcome(
    operationId: operationId,
    ownerId: ownerId,
    reverted: false,
  );

  /// A rejecting double owns no legacy data, so it migrates nothing.
  @override
  Future<int> migrateLegacyOwner(OwnerId ownerId) async => 0;
}

void main() {
  group('entries', () {
    late FakeFirebaseFirestore firestore;

    setUp(() {
      firestore = FakeFirebaseFirestore();
    });

    FirestoreShoppingListsApi buildApi() =>
        FirestoreShoppingListsApi(firestore, FirestoreInventoryApi(firestore));

    test('adds, lists, reads, updates, and removes entries', () async {
      final api = buildApi();
      final entry = await api.addEntry(
        owner,
        listId: 'list-1',
        product: milk,
        quantity: 2,
        notes: 'the blue one',
      );
      expect(entry.listId, 'list-1');
      expect(entry.product, milk);
      expect(entry.quantity, 2);
      expect(entry.checked, false);

      await api.addFreeTextEntry(
        owner,
        listId: 'list-1',
        name: 'Hand soap',
        quantity: 3,
      );
      await api.addEntry(owner, listId: 'list-2', product: milk, quantity: 1);

      final list1 = await api.listEntries(owner, listId: 'list-1');
      expect(list1, hasLength(2));
      expect(list1.map((e) => e.product.name), contains('Hand soap'));

      final all = await api.listEntries(owner);
      expect(all, hasLength(3));
      expect((await api.getEntry(owner, entry.id))!.notes, 'the blue one');

      final updated = await api.updateEntry(
        (await api.getEntry(
          owner,
          entry.id,
        ))!.copyWithForTest(quantity: 5, notes: 'any'),
      );
      expect(updated.quantity, 5);

      await api.removeEntry(owner, entry.id);
      expect(await api.getEntry(owner, entry.id), isNull);
      expect(await api.listEntries(owner), hasLength(2));
    });

    test('rejects a non-positive quantity and a blank name', () async {
      final api = buildApi();
      await expectLater(
        api.addEntry(owner, listId: 'l', product: milk, quantity: 0),
        throwsArgumentError,
      );
      await expectLater(
        api.addFreeTextEntry(owner, listId: 'l', name: ''),
        throwsArgumentError,
      );
      expect(await api.listEntries(owner), isEmpty);
    });

    test('a free-text entry has no catalog provenance (#712)', () async {
      final api = buildApi();
      final entry = await api.addFreeTextEntry(
        owner,
        listId: 'list-1',
        name: 'Hand soap',
        quantity: 2,
      );
      expect(entry.product.name, 'Hand soap');
      expect(entry.product.productId.value.startsWith('text:'), true);

      final doc =
          (await firestore
                  .collection('owners')
                  .doc(owner.value)
                  .collection('shopping')
                  .doc(entry.id.value)
                  .get())
              .data()!;
      expect(doc['catalogId'], isNull);
      expect(doc['name'], 'Hand soap');

      final read = await api.getEntry(owner, entry.id);
      expect(read!.product.name, 'Hand soap');
    });
  });

  group('buying', () {
    late FakeFirebaseFirestore firestore;
    late FirestoreInventoryApi inventory;
    late RecordingBus bus;

    setUp(() {
      firestore = FakeFirebaseFirestore();
      bus = RecordingBus();
      inventory = FirestoreInventoryApi(firestore, eventBus: bus);
    });

    FirestoreShoppingListsApi buildApi({InventoryApi? inv}) =>
        FirestoreShoppingListsApi(firestore, inv ?? inventory, eventBus: bus);

    test('markBought creates exactly one inventory entry; a retry is a '
        'duplicate (#712)', () async {
      final api = buildApi();
      final entry = await api.addEntry(
        owner,
        listId: 'list-1',
        product: milk,
        quantity: 2,
      );

      final bought = await api.markBought(owner, entry.id);
      expect(bought.duplicate, false);
      expect(bought.entry.checked, true);
      expect(bought.entry.boughtAt, isNotNull);
      expect(bought.stockOutcome!.entries.single.quantity, 2);

      // Exactly one inventory entry exists for the product.
      final inventoryDocs = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('inventory')
          .get();
      expect(inventoryDocs.docs, hasLength(1));
      expect(inventoryDocs.docs.single.data()['quantity'], 2);

      // Retrying does not duplicate stock, events, or entries.
      final retry = await api.markBought(owner, entry.id);
      expect(retry.duplicate, true);
      expect(retry.entry.checked, true);
      final after = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('inventory')
          .get();
      expect(after.docs, hasLength(1));
      expect(after.docs.single.data()['quantity'], 2);
      expect(bus.events.whereType<ItemBought>(), hasLength(1));
      expect(bus.events.whereType<ItemBought>().single.listEntryId, entry.id);
    });

    test('markBought persists its operation before applying', () async {
      final api = buildApi();
      final entry = await api.addEntry(owner, listId: 'list-1', product: milk);

      await api.markBought(owner, entry.id);
      final read = await api.getEntry(owner, entry.id);
      expect(read!.pendingOperationId, OperationId('buy:${entry.id.value}'));
      expect(
        (await firestore
                .collection('owners')
                .doc(owner.value)
                .collection('effects')
                .doc('buy:${entry.id.value}')
                .get())
            .exists,
        true,
      );
    });

    test('markBought accepts an explicit operation id', () async {
      final api = buildApi();
      final entry = await api.addEntry(owner, listId: 'list-1', product: milk);
      final bought = await api.markBought(
        owner,
        entry.id,
        operationId: const OperationId('receipt-4711'),
      );
      expect(bought.duplicate, false);
      final retry = await api.markBought(
        owner,
        entry.id,
        operationId: const OperationId('receipt-4711'),
      );
      expect(retry.duplicate, true);
      expect(
        (await firestore
                .collection('owners')
                .doc(owner.value)
                .collection('effects')
                .doc('receipt-4711')
                .get())
            .exists,
        true,
      );
    });

    test('a rejected buy publishes ItemBuyRejected and rethrows', () async {
      final api = buildApi(inv: const RejectingInventoryApi());
      final entry = await api.addEntry(owner, listId: 'list-1', product: milk);

      await expectLater(
        api.markBought(owner, entry.id),
        throwsA(isA<FileSystemException>()),
      );
      expect(bus.events.whereType<ItemBuyRejected>(), hasLength(1));
      final rejected = bus.events.whereType<ItemBuyRejected>().single;
      expect(rejected.listEntryId, entry.id);
      expect(rejected.line.product, milk);

      // The item stays on its list, unchecked, for a clean retry.
      final read = await api.getEntry(owner, entry.id);
      expect(read!.checked, false);
    });

    test('revertBuy unchecks the entry and reverts the stock', () async {
      final api = buildApi();
      final entry = await api.addEntry(
        owner,
        listId: 'list-1',
        product: milk,
        quantity: 3,
      );
      await api.markBought(owner, entry.id);
      expect(
        (await firestore
                .collection('owners')
                .doc(owner.value)
                .collection('inventory')
                .get())
            .docs
            .single
            .data()['quantity'],
        3,
      );

      final reverted = await api.revertBuy(owner, entry.id);
      expect(reverted.reverted, true);
      final unchecked = await api.getEntry(owner, entry.id);
      expect(unchecked!.checked, false);
      expect(unchecked.boughtAt, isNull);
      expect(
        (await firestore
                .collection('owners')
                .doc(owner.value)
                .collection('inventory')
                .get())
            .docs
            .single
            .data()['quantity'],
        0,
      );

      // Buying again after a revert adds fresh stock under a fresh
      // operation, instead of colliding with the reverted ledger entry.
      final again = await api.markBought(owner, entry.id);
      expect(again.duplicate, false);
      expect(
        (await firestore
                .collection('owners')
                .doc(owner.value)
                .collection('inventory')
                .get())
            .docs
            .single
            .data()['quantity'],
        3,
      );
      expect(bus.events.whereType<ItemBought>(), hasLength(2));
    });
  });

  group('#712 acceptance', () {
    test('discarding the expired entry leaves the other entry and the list '
        'entry unchanged (AC 1)', () async {
      final firestore = FakeFirebaseFirestore();
      final inventory = FirestoreInventoryApi(firestore);
      final shopping = FirestoreShoppingListsApi(firestore, inventory);

      final expired = await inventory.addEntry(
        owner,
        product: milk,
        quantity: 1,
        operationId: const OperationId('add-expired'),
        expiryDate: expirySoon,
      );
      final fresh = await inventory.addEntry(
        owner,
        product: milk,
        quantity: 4,
        operationId: const OperationId('add-fresh'),
        expiryDate: expiryLate,
      );
      final listEntry = await shopping.addEntry(
        owner,
        listId: 'list-1',
        product: milk,
        quantity: 2,
      );

      final discarded = await inventory.discardEntry(
        owner,
        expired.id,
        quantity: 1,
        operationId: const OperationId('discard-expired'),
      );
      expect(discarded.entries.single.quantity, 0);

      expect((await inventory.getEntry(owner, expired.id))!.quantity, 0);
      expect((await inventory.getEntry(owner, fresh.id))!.quantity, 4);
      final listRead = await shopping.getEntry(owner, listEntry.id);
      expect(listRead!.checked, false);
      expect(listRead.quantity, 2);
    });

    test('deleting the underlying product leaves entries displayable and '
        'operable (AC 2)', () async {
      final firestore = FakeFirebaseFirestore();
      await firestore.collection('products').doc('milk').set({
        'id': 'milk',
        'name': 'Milk',
        'userId': owner.value,
      });
      final inventory = FirestoreInventoryApi(firestore);
      final shopping = FirestoreShoppingListsApi(firestore, inventory);

      final entry = await inventory.addEntry(
        owner,
        product: milk,
        quantity: 2,
        operationId: const OperationId('add-1'),
      );
      final listEntry = await shopping.addEntry(
        owner,
        listId: 'list-1',
        product: milk,
      );

      await firestore.collection('products').doc('milk').delete();

      final read = await inventory.getEntry(owner, entry.id);
      expect(read!.product.name, 'Milk');
      expect(read.product.barcode, '1234');
      final consumed = await inventory.consumeEntry(
        owner,
        entry.id,
        quantity: 1,
        operationId: const OperationId('consume-1'),
      );
      expect(consumed.entries.single.quantity, 1);

      final bought = await shopping.markBought(owner, listEntry.id);
      expect(bought.duplicate, false);
      final listRead = await shopping.getEntry(owner, listEntry.id);
      expect(listRead!.product.name, 'Milk');
      expect(listRead.checked, true);
    });
  });

  group('FakeShoppingListsApi', () {
    test('mirrors the firestore buy and revert semantics', () async {
      final inventory = FakeInventoryApi();
      final shopping = FakeShoppingListsApi(inventory: inventory);
      final entry = await shopping.addEntry(
        owner,
        listId: 'list-1',
        product: milk,
        quantity: 2,
      );

      final bought = await shopping.markBought(owner, entry.id);
      expect(bought.duplicate, false);
      expect(bought.entry.checked, true);
      expect(inventory.stockOf(const ProductId('milk')), 2);

      final retry = await shopping.markBought(owner, entry.id);
      expect(retry.duplicate, true);
      expect(inventory.stockOf(const ProductId('milk')), 2);
      expect(shopping.publishedEvents.whereType<ItemBought>(), hasLength(1));

      final reverted = await shopping.revertBuy(owner, entry.id);
      expect(reverted.reverted, true);
      expect(inventory.stockOf(const ProductId('milk')), 0);
      expect((await shopping.getEntry(owner, entry.id))!.checked, false);

      final again = await shopping.markBought(owner, entry.id);
      expect(again.duplicate, false);
      expect(inventory.stockOf(const ProductId('milk')), 2);
    });

    test('free-text entries and rejection mirror firestore too', () async {
      final shopping = FakeShoppingListsApi(
        inventory: const RejectingInventoryApi(),
      );
      final entry = await shopping.addFreeTextEntry(
        owner,
        listId: 'list-1',
        name: 'Hand soap',
      );
      await expectLater(
        shopping.markBought(owner, entry.id),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        shopping.publishedEvents.whereType<ItemBuyRejected>(),
        hasLength(1),
      );
      expect((await shopping.getEntry(owner, entry.id))!.checked, false);
    });
  });

  group('legacy catalogueId rules fallback (#897)', () {
    test(
      'addEntry and updateEntry retry with catalogueId when rules reject catalogId',
      () async {
        final raw = FakeFirebaseFirestore();
        final gated = RuleGatedFirestore(raw, (op, path, data) {
          if (op == 'set' &&
              path.startsWith('owners/${owner.value}/shopping/') &&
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
        final shopping = FirestoreShoppingListsApi(
          gated,
          FakeInventoryApi(),
          eventBus: RecordingBus(),
          store: store,
        );

        final created = await shopping.addEntry(
          owner,
          listId: 'list-1',
          product: milk,
          quantity: 2,
        );
        expect(created.product.productId, const ProductId('milk'));
        expect(
          await scope.getBool(DomainMigrationMarkers.catalogPath),
          isFalse,
        );

        final stored = await raw
            .collection('owners')
            .doc(owner.value)
            .collection('shopping')
            .doc(created.id.value)
            .get();
        expect(stored.data()!['catalogueId'], 'milk');
        expect(stored.data()!.containsKey('catalogId'), isFalse);

        final updated = await shopping.updateEntry(
          created.copyWithForTest(quantity: 5, notes: '2%'),
        );
        expect(updated.quantity, 5);
        expect(updated.notes, '2%');
        expect(updated.product.productId, const ProductId('milk'));

        final storedAfter = await raw
            .collection('owners')
            .doc(owner.value)
            .collection('shopping')
            .doc(created.id.value)
            .get();
        expect(storedAfter.data()!['catalogueId'], 'milk');
        expect(storedAfter.data()!.containsKey('catalogId'), isFalse);
      },
    );

    test(
      'rethrows permission-denied when both catalogId and catalogueId are rejected',
      () async {
        final raw = FakeFirebaseFirestore();
        final gated = RuleGatedFirestore(raw, (op, path, data) {
          if (op == 'set' &&
              path.startsWith('owners/${owner.value}/shopping/')) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
            );
          }
        });
        final shopping = FirestoreShoppingListsApi(
          gated,
          FakeInventoryApi(),
          eventBus: RecordingBus(),
        );

        await expectLater(
          shopping.addEntry(owner, listId: 'list-1', product: milk),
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
        final raw = FakeFirebaseFirestore();
        final gated = RuleGatedFirestore(raw, (op, path, data) {
          if (data != null && data.containsKey('catalogueId')) {
            legacyAttempted = true;
          }
          if (op == 'set' &&
              path.startsWith('owners/${owner.value}/shopping/')) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'unavailable',
            );
          }
        });
        final shopping = FirestoreShoppingListsApi(
          gated,
          FakeInventoryApi(),
          eventBus: RecordingBus(),
        );

        await expectLater(
          shopping.addEntry(owner, listId: 'list-1', product: milk),
          throwsA(
            isA<FirebaseException>().having(
              (e) => e.code,
              'code',
              'unavailable',
            ),
          ),
        );
        expect(legacyAttempted, isFalse);
        final docs = await raw
            .collection('owners')
            .doc(owner.value)
            .collection('shopping')
            .get();
        expect(docs.docs, isEmpty);
      },
    );
  });
}

/// Test-only copy helper: updateEntry stores the entry as given.
extension on ShoppingListEntry {
  ShoppingListEntry copyWithForTest({int? quantity, String? notes}) =>
      ShoppingListEntry(
        id: id,
        ownerId: ownerId,
        listId: listId,
        product: product,
        quantity: quantity ?? this.quantity,
        checked: checked,
        notes: notes ?? this.notes,
        pendingOperationId: pendingOperationId,
        boughtAt: boughtAt,
        legacyProductId: legacyProductId,
        legacyTextItemId: legacyTextItemId,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
}
