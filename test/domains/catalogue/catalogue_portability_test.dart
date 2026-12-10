import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/catalogue/src/catalogue_portability.dart';
import 'package:foodsavr/domains/catalogue/src/firestore_catalogue_api.dart';

import 'helpers.dart';

void main() {
  late FakeFirebaseFirestore firestore;
  late FirestoreCatalogueApi api;
  late CatalogueExportContributor exporter;
  late CatalogueErasureHandler eraser;

  setUp(() {
    firestore = FakeFirebaseFirestore();
    api = FirestoreCatalogueApi.withRegistry(
      firestore,
      CatalogueLookupRegistry([]),
    );
    exporter = CatalogueExportContributor(firestore);
    eraser = CatalogueErasureHandler(firestore);
  });

  test('exports the owner personal catalogue as entries', () async {
    await api.savePersonal(entry('e-1'));
    await api.savePersonal(entry('e-2', name: 'Bread'));
    await api.savePersonal(
      entry('e-3', ownerId: const OwnerId('owner-2'), name: 'Cheese'),
    );

    final section = await exporter.export(owner);

    expect(section.domain, 'catalogue');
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
        .collection('catalogue')
        .get();
    expect(remaining.docs, isEmpty);

    // A rerun after a failure or a repeat erase stays complete and safe.
    await eraser.erase(owner);

    final otherOwner = await firestore
        .collection('owners')
        .doc('owner-2')
        .collection('catalogue')
        .get();
    expect(otherOwner.docs, hasLength(1));
  });

  test('erases queued candidates with the personal catalogue', () async {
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
