import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/src/catalog_portability.dart';
import 'package:foodsavr/domains/catalog/src/firestore_catalog_api.dart';

import 'helpers.dart';

void main() {
  late FakeFirebaseFirestore firestore;
  late FirestoreCatalogApi api;
  late CatalogExportContributor exporter;
  late CatalogErasureHandler eraser;

  setUp(() {
    firestore = FakeFirebaseFirestore();
    api = FirestoreCatalogApi.withRegistry(
      firestore,
      CatalogLookupRegistry([]),
    );
    exporter = CatalogExportContributor(firestore);
    eraser = CatalogErasureHandler(firestore);
  });

  test('exports the owner personal catalog as entries', () async {
    await api.savePersonal(entry('e-1'));
    await api.savePersonal(entry('e-2', name: 'Bread'));
    await api.savePersonal(
      entry('e-3', ownerId: const OwnerId('owner-2'), name: 'Cheese'),
    );

    final section = await exporter.export(owner);

    expect(section.domain, 'catalog');
    final entries = section.data['entries'] as List;
    expect(entries.map((e) => e['id']), ['e-1', 'e-2']);
    expect(entries.first['name'], 'Milk');
    expect(entries.first['schemaVersion'], 1);
    expect(section.data['candidates'], isEmpty);
  });

  test('erases more than 500 documents in bounded chunks', () async {
    for (var i = 0; i < 550; i++) {
      await api.savePersonal(entry('e-$i', name: 'Item $i', barcode: null));
    }
    await api.savePersonal(
      entry('e-other', ownerId: const OwnerId('owner-2'), name: 'Cheese'),
    );

    await eraser.erase(owner);

    final remaining = await firestore
        .collection('owners')
        .doc(owner.value)
        .collection('catalog')
        .get();
    expect(remaining.docs, isEmpty);

    // A rerun after a failure or a repeat erase stays complete and safe.
    await eraser.erase(owner);

    final otherOwner = await firestore
        .collection('owners')
        .doc('owner-2')
        .collection('catalog')
        .get();
    expect(otherOwner.docs, hasLength(1));
  });

  test('erases queued candidates with the personal catalog', () async {
    await api.savePersonal(entry('e-1'));
    await api.submitGlobalCandidate(entry('cand-1'));

    await eraser.erase(owner);

    expect(
      (await firestore
              .collection('owners')
              .doc(owner.value)
              .collection('candidates')
              .get())
          .docs,
      isEmpty,
    );
  });
}
