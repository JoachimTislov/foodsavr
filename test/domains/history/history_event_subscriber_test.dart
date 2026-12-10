import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/domains/history/api.dart';
import 'package:foodsavr/domains/history/src/firestore_history_api.dart';
import 'package:foodsavr/domains/history/src/history_event_subscriber.dart';
import 'package:foodsavr/domains/history/testing.dart';
import 'package:foodsavr/platform/events/domain_event_bus.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

import 'helpers.dart';

class _RecordingSubscriber implements DomainEventSubscriber {
  final received = <DomainEvent>[];

  @override
  String get name => 'recording';

  @override
  Future<void> onEvent(DomainEvent event) async => received.add(event);
}

void main() {
  test(
    'the bus hands a published event to history, which records it',
    () async {
      final firestore = FakeFirebaseFirestore();
      final api = FirestoreHistoryApi(
        fakeOpener(firestore),
        InMemoryLocalKeyValueStore(),
      );
      final bus = InMemoryDomainEventBus(
        subscribers: [HistoryEventSubscriber(api)],
      );
      final event = stockAdded('evt-1', DateTime.utc(2026, 12, 10, 8));

      await bus.publish(event);

      final recorded = await api.query(HistoryQuery(ownerId: owner));
      expect(recorded.map((e) => e.eventId), ['evt-1']);
      expect(
        (await historyOf(firestore, owner).doc('evt-1').get()).exists,
        isTrue,
      );
    },
  );

  test('a failing history never blocks the producer or its peers', () async {
    final failing = HistoryEventSubscriber(ThrowingHistoryApi());
    final healthy = _RecordingSubscriber();
    final bus = InMemoryDomainEventBus(subscribers: [failing, healthy]);
    final event = stockAdded('evt-1', DateTime.utc(2026, 12, 10, 8));

    await bus.publish(event);

    expect(healthy.received, [event]);
  });

  test('the subscriber delegates to the api it was built with', () async {
    final api = FakeHistoryApi();
    final subscriber = HistoryEventSubscriber(api);
    final event = stockAdded('evt-1', DateTime.utc(2026, 12, 10, 8));

    await subscriber.onEvent(event);

    expect(api.recorded, [event]);
    expect(subscriber.name, 'history');
  });
}
