import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/history/src/firestore_history_api.dart';
import 'package:foodsavr/domains/history/src/history_portability.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

import 'helpers.dart';

void main() {
  late FakeFirebaseFirestore firestore;
  late InMemoryLocalKeyValueStore store;
  late FirestoreHistoryApi api;
  late HistoryExportContributor exporter;
  late HistoryErasureHandler eraser;

  setUp(() {
    firestore = FakeFirebaseFirestore();
    store = InMemoryLocalKeyValueStore();
    api = FirestoreHistoryApi(fakeOpener(firestore), store);
    exporter = HistoryExportContributor(fakeOpener(firestore), store);
    eraser = HistoryErasureHandler(fakeOpener(firestore), store);
  });

  test('exports the events and the capture setting', () async {
    await api.setPurchaseCaptureEnabled(owner, true);
    await api.record(stockAdded('evt-1', DateTime.utc(2026, 12, 10, 8)));
    await api.record(purchaseRecorded('evt-2', DateTime.utc(2026, 12, 10, 9)));

    final section = await exporter.export(owner);

    expect(section.domain, 'history');
    final events = section.data['events'] as List;
    expect(events.map((e) => e['eventId']), ['evt-2', 'evt-1']);
    expect(section.data['purchaseCaptureEnabled'], isTrue);
  });

  test(
    'erases more than 500 events in bounded chunks and wipes the store',
    () async {
      await api.setPurchaseCaptureEnabled(owner, true);
      for (var i = 0; i < 550; i++) {
        await api.record(
          stockAdded('evt-$i', DateTime.utc(2026, 12, 10, 8, i ~/ 60, i % 60)),
        );
      }
      await api.record(
        stockAdded(
          'evt-other',
          DateTime.utc(2026, 12, 10, 8),
          ownerId: const OwnerId('owner-2'),
        ),
      );

      await eraser.erase(owner);

      expect((await historyOf(firestore, owner).get()).docs, isEmpty);
      expect(await api.isPurchaseCaptureEnabled(owner), isFalse);

      // A rerun after a failure or a repeat erase stays complete and safe.
      await eraser.erase(owner);

      final otherOwner = await historyOf(
        firestore,
        const OwnerId('owner-2'),
      ).get();
      expect(otherOwner.docs, hasLength(1));
    },
  );
}
