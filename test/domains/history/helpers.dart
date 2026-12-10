import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';

import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/purchase_observed.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/history/src/firestore_opener.dart';

/// The owner most history tests act as.
const owner = OwnerId('owner-1');

/// One product most events carry.
const milk = ProductSnapshot(
  productId: ProductId('milk'),
  name: 'Milk',
  barcode: '4006381333931',
  category: 'dairy',
  unit: 'l',
);

const milkLine = StockLine(product: milk, quantity: 2);

/// One event of every [DomainEvent] type, oldest first: an hour between
/// events, ids in call order.
List<DomainEvent> everyEventType({OwnerId ownerId = owner}) {
  var hour = 0;
  DateTime next() => DateTime.utc(2026, 12, 10, 8 + (hour++));

  final addedAt = next();
  final boughtAt = next();
  final consumedAt = next();
  final discardedAt = next();
  final rejectedAt = next();
  final revertedAt = next();
  final purchaseAt = next();

  return [
    StockAdded(
      eventId: 'evt-added',
      ownerId: ownerId,
      occurredAt: addedAt,
      operationId: const OperationId('op-added'),
      lines: const [milkLine],
    ),
    ItemBought(
      eventId: 'evt-bought',
      ownerId: ownerId,
      occurredAt: boughtAt,
      listEntryId: const ListEntryId('le-1'),
      line: milkLine,
    ),
    StockConsumed(
      eventId: 'evt-consumed',
      ownerId: ownerId,
      occurredAt: consumedAt,
      operationId: const OperationId('op-consumed'),
      lines: const [milkLine],
    ),
    StockDiscarded(
      eventId: 'evt-discarded',
      ownerId: ownerId,
      occurredAt: discardedAt,
      operationId: const OperationId('op-discarded'),
      lines: const [milkLine],
    ),
    ItemBuyRejected(
      eventId: 'evt-rejected',
      ownerId: ownerId,
      occurredAt: rejectedAt,
      listEntryId: const ListEntryId('le-2'),
      line: milkLine,
    ),
    StockEffectReverted(
      eventId: 'evt-reverted',
      ownerId: ownerId,
      occurredAt: revertedAt,
      operationId: const OperationId('op-reverted'),
      effect: StockEffectKind.add,
      shortfall: 1,
    ),
    PurchaseRecorded(
      eventId: 'evt-purchase',
      ownerId: ownerId,
      occurredAt: purchaseAt,
      observation: PurchaseObserved(
        observationId: 'obs-1',
        ownerId: ownerId,
        occurredAt: purchaseAt,
        items: const [PurchasedItem(product: milk, quantity: 2)],
        store: 'Fake Market',
      ),
    ),
  ];
}

/// A fresh stock event with its own id and time, for capture and idempotence
/// tests.
StockAdded stockAdded(
  String eventId,
  DateTime occurredAt, {
  OwnerId ownerId = owner,
  String operationId = 'op-1',
}) => StockAdded(
  eventId: eventId,
  ownerId: ownerId,
  occurredAt: occurredAt,
  operationId: OperationId(operationId),
  lines: const [milkLine],
);

/// A fresh observed purchase with its own id and time.
PurchaseRecorded purchaseRecorded(
  String eventId,
  DateTime occurredAt, {
  OwnerId ownerId = owner,
}) => PurchaseRecorded(
  eventId: eventId,
  ownerId: ownerId,
  occurredAt: occurredAt,
  observation: PurchaseObserved(
    observationId: 'obs-$eventId',
    ownerId: ownerId,
    occurredAt: occurredAt,
    items: const [PurchasedItem(product: milk, quantity: 1)],
    store: 'Fake Market',
  ),
);

/// A [FakeFirebaseFirestore] wrapped in the opener the history adapter takes.
FirestoreOpener fakeOpener(FakeFirebaseFirestore firestore) =>
    FixedFirestoreOpener(firestore);

/// The history collection of [ownerId] in [firestore].
CollectionReference<Map<String, dynamic>> historyOf(
  FakeFirebaseFirestore firestore,
  OwnerId ownerId,
) => firestore.collection('owners').doc(ownerId.value).collection('history');
