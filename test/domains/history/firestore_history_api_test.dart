import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/history/api.dart';
import 'package:foodsavr/domains/history/src/firestore_history_api.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

import 'helpers.dart';

void main() {
  late FakeFirebaseFirestore firestore;
  late InMemoryLocalKeyValueStore store;
  late FirestoreHistoryApi api;

  setUp(() {
    firestore = FakeFirebaseFirestore();
    store = InMemoryLocalKeyValueStore();
    api = FirestoreHistoryApi(fakeOpener(firestore), store);
  });

  group('recording', () {
    setUp(() async {
      // The purchase event of everyEventType() needs the D4 opt-in.
      await api.setPurchaseCaptureEnabled(owner, true);
    });

    test('appends in the rules shape under owners/{ownerId}/history', () async {
      await api.record(stockAdded('evt-1', DateTime.utc(2026, 12, 10, 8)));

      final doc = await historyOf(firestore, owner).doc('evt-1').get();
      expect(doc.exists, true);
      final data = doc.data()!;
      expect(data['eventId'], 'evt-1');
      expect(data['ownerId'], owner.value);
      expect(data['type'], 'stock.added');
      expect(data['schemaVersion'], 1);
      expect(data['occurredAt'], '2026-12-10T08:00:00.000Z');
      expect(data['recordedAt'], isA<Timestamp>());
      expect(data['operationId'], 'op-1');
      expect(data['lines'], [
        {
          'product': {
            'productId': 'milk',
            'name': 'Milk',
            'barcode': '4006381333931',
            'category': 'dairy',
            'unit': 'l',
          },
          'quantity': 2.0,
        },
      ]);
    });

    test('records every event type and round-trips it', () async {
      final events = everyEventType();
      for (final event in events) {
        await api.record(event);
      }

      final recorded = await api.query(HistoryQuery(ownerId: owner));

      // Newest first, and each event survives its own JSON round-trip.
      expect(recorded, events.reversed.toList());
      for (final event in recorded) {
        expect(DomainEvent.fromJson(event.toJson()), event);
      }
    });

    test('a repeated eventId is a no-op that never overwrites', () async {
      final first = stockAdded('evt-1', DateTime.utc(2026, 12, 10, 8));
      await api.record(first);

      // The same id arrives again, with different content: the fact that
      // happened first stays as it was recorded.
      await api.record(
        stockAdded('evt-1', DateTime.utc(2026, 12, 11, 9), operationId: 'op-2'),
      );

      final doc = await historyOf(firestore, owner).doc('evt-1').get();
      expect(doc.data()!['occurredAt'], '2026-12-10T08:00:00.000Z');
      expect(doc.data()!['operationId'], 'op-1');
      expect((await historyOf(firestore, owner).get()).docs, hasLength(1));
    });

    test('keeps each owner history separate', () async {
      await api.record(
        stockAdded('evt-1', DateTime.utc(2026, 12, 10, 8), ownerId: owner),
      );
      await api.record(
        stockAdded(
          'evt-2',
          DateTime.utc(2026, 12, 10, 9),
          ownerId: const OwnerId('owner-2'),
        ),
      );

      expect(
        (await api.query(HistoryQuery(ownerId: owner))).map((e) => e.eventId),
        ['evt-1'],
      );
      expect(
        (await api.query(
          HistoryQuery(ownerId: const OwnerId('owner-2')),
        )).map((e) => e.eventId),
        ['evt-2'],
      );
    });
  });

  group('querying with the single-field invariant', () {
    setUp(() async {
      // The purchase event of everyEventType() needs the D4 opt-in.
      await api.setPurchaseCaptureEnabled(owner, true);
    });

    test('orders by occurredAt, newest first', () async {
      final events = everyEventType();
      // Record newest first, to prove the order comes from the query.
      for (final event in events.reversed) {
        await api.record(event);
      }

      final queried = await api.query(HistoryQuery(ownerId: owner));

      expect(
        queried.map((e) => e.eventId),
        events.reversed.map((e) => e.eventId),
      );
    });

    test('bounds on occurredAt are inclusive', () async {
      final events = everyEventType();
      for (final event in events) {
        await api.record(event);
      }
      final middle = events[3].occurredAt;

      final windowed = await api.query(
        HistoryQuery(ownerId: owner, since: middle, until: middle),
      );

      expect(windowed.map((e) => e.eventId), [events[3].eventId]);
    });

    test('since and until exclude what fell outside', () async {
      final events = everyEventType();
      for (final event in events) {
        await api.record(event);
      }

      final sinceQuery = await api.query(
        HistoryQuery(ownerId: owner, since: events[2].occurredAt),
      );
      expect(
        sinceQuery.map((e) => e.eventId),
        events.reversed.take(5).map((e) => e.eventId),
      );

      final untilQuery = await api.query(
        HistoryQuery(ownerId: owner, until: events[2].occurredAt),
      );
      expect(untilQuery, hasLength(3));
    });

    test('filters types in Dart, after the occurredAt ordering', () async {
      final events = everyEventType();
      for (final event in events) {
        await api.record(event);
      }

      final consumed = await api.query(
        HistoryQuery(
          ownerId: owner,
          types: const {'stock.consumed', 'purchase.recorded'},
        ),
      );

      expect(consumed.map((e) => e.type), [
        'purchase.recorded',
        'stock.consumed',
      ]);
    });

    test('applies the limit after the types filter', () async {
      final events = everyEventType();
      for (final event in events) {
        await api.record(event);
      }

      final limited = await api.query(
        HistoryQuery(
          ownerId: owner,
          types: const {'stock.added', 'stock.consumed', 'stock.discarded'},
          limit: 2,
        ),
      );

      expect(limited.map((e) => e.eventId), ['evt-discarded', 'evt-consumed']);
    });

    test('a limit without a type filter caps the newest events', () async {
      final events = everyEventType();
      for (final event in events) {
        await api.record(event);
      }

      expect(
        await api.query(HistoryQuery(ownerId: owner, limit: 3)),
        hasLength(3),
      );
    });

    test('skips malformed documents without failing the query', () async {
      await api.record(stockAdded('evt-1', DateTime.utc(2026, 12, 10, 8)));
      await historyOf(firestore, owner).doc('evt-broken').set({
        'eventId': 'evt-broken',
        'ownerId': owner.value,
        'type': 'stock.fromTheFuture',
        'schemaVersion': 1,
        'occurredAt': '2026-12-10T09:00:00.000Z',
      });

      final queried = await api.query(HistoryQuery(ownerId: owner));

      expect(queried.map((e) => e.eventId), ['evt-1']);
    });
  });

  group('the D4 observed-purchase capture switch', () {
    test('capture is off until the owner opts in', () async {
      expect(await api.isPurchaseCaptureEnabled(owner), isFalse);

      await api.record(
        purchaseRecorded('evt-p-1', DateTime.utc(2026, 12, 10, 8)),
      );

      expect(
        (await historyOf(firestore, owner).doc('evt-p-1').get()).exists,
        isFalse,
      );
    });

    test('an opted-in owner records observed purchases', () async {
      await api.setPurchaseCaptureEnabled(owner, true);

      await api.record(
        purchaseRecorded('evt-p-1', DateTime.utc(2026, 12, 10, 8)),
      );

      expect(await api.isPurchaseCaptureEnabled(owner), isTrue);
      expect(
        (await api.query(HistoryQuery(ownerId: owner))).map((e) => e.eventId),
        ['evt-p-1'],
      );
    });

    test('non-purchase events record while capture is off', () async {
      await api.record(stockAdded('evt-1', DateTime.utc(2026, 12, 10, 8)));

      expect(
        (await api.query(HistoryQuery(ownerId: owner))).map((e) => e.eventId),
        ['evt-1'],
      );
    });

    test('turning capture off again drops new purchases', () async {
      await api.setPurchaseCaptureEnabled(owner, true);
      await api.setPurchaseCaptureEnabled(owner, false);

      await api.record(
        purchaseRecorded('evt-p-1', DateTime.utc(2026, 12, 10, 8)),
      );

      expect(
        (await historyOf(firestore, owner).doc('evt-p-1').get()).exists,
        isFalse,
      );
    });

    test(
      'the switch persists in the history scope of the local store',
      () async {
        await api.setPurchaseCaptureEnabled(owner, true);

        // A second adapter over the same store reads the same switch, proving
        // the setting outlives the adapter.
        final reread = FirestoreHistoryApi(fakeOpener(firestore), store);
        expect(await reread.isPurchaseCaptureEnabled(owner), isTrue);

        // And another owner's switch stays untouched.
        expect(
          await store
              .scopeForOwner('history', const OwnerId('owner-2'))
              .getBool('purchaseCaptureEnabled'),
          isNull,
        );
      },
    );
  });
}
