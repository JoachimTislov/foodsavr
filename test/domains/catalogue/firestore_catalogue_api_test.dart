import 'package:clock/clock.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/catalogue/src/firestore_catalogue_api.dart';

import 'helpers.dart';

void main() {
  late FakeFirebaseFirestore firestore;
  late FirestoreCatalogueApi api;

  setUp(() {
    firestore = FakeFirebaseFirestore();
    api = FirestoreCatalogueApi.withRegistry(
      firestore,
      CatalogueLookupRegistry([]),
      clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
    );
  });

  group('personal CRUD', () {
    test('saves under owners/{ownerId}/catalogue in the rules shape', () async {
      await api.savePersonal(entry('e-1', barcode: '4006381333931'));

      final doc = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('catalogue')
          .doc('e-1')
          .get();

      expect(doc.exists, true);
      final data = doc.data()!;
      expect(data['id'], 'e-1');
      expect(data['ownerId'], owner.value);
      expect(data['name'], 'Milk');
      expect(data['barcode'], '4006381333931');
      expect(data['schemaVersion'], 1);
      expect(data['brand'], 'Tine');
      expect(data['category'], 'dairy');
      expect(data['defaultShelfLifeDays'], 7);
      expect(data['unit'], 'l');
      expect(data['imageUrl'], 'https://example.com/milk.png');
      expect(data['source'], 'manual');
      expect(data['notes'], 'full fat');
      expect(data['tags'], ['organic', 'dairy']);
      expect(data['globalProductId'], isNull);
      expect(data['createdAt'], '2026-12-10T08:00:00.000Z');
      expect(data['updatedAt'], '2026-12-10T08:00:00.000Z');
    });

    test('creates and reads back an entry unchanged', () async {
      final saved = await api.savePersonal(entry('e-1'));
      expect(await api.getPersonal(owner, 'e-1'), saved);
    });

    test('keeps createdAt and moves updatedAt on a re-save', () async {
      final first = await api.savePersonal(entry('e-1'));
      final second = await api.savePersonal(
        entry('e-1', name: 'Oat milk', createdAt: first.createdAt),
      );

      expect(second.createdAt, first.createdAt);
      final stored = await api.getPersonal(owner, 'e-1');
      expect(stored!.name, 'Oat milk');
      expect(stored.createdAt, first.createdAt);
    });

    test('rejects a blank name without writing', () async {
      await expectLater(
        api.savePersonal(entry('e-1', name: '   ')),
        throwsArgumentError,
      );
      expect(
        (await firestore
                .collection('owners')
                .doc(owner.value)
                .collection('catalogue')
                .doc('e-1')
                .get())
            .exists,
        isFalse,
      );
    });

    test('lists only the owner entries, newest save last', () async {
      await api.savePersonal(entry('e-1'));
      await api.savePersonal(entry('e-2', name: 'Bread'));
      await api.savePersonal(
        entry('e-3', ownerId: const OwnerId('owner-2'), name: 'Cheese'),
      );

      final listed = await api.listPersonal(owner);
      expect(listed.map((e) => e.id), ['e-1', 'e-2']);
      expect(
        (await api.listPersonal(const OwnerId('owner-2'))).map((e) => e.id),
        ['e-3'],
      );
    });

    test('getPersonal returns null for a missing entry', () async {
      expect(await api.getPersonal(owner, 'nope'), isNull);
    });

    test('deletes a personal entry', () async {
      await api.savePersonal(entry('e-1'));
      await api.deletePersonal(owner, 'e-1');
      expect(await api.getPersonal(owner, 'e-1'), isNull);
    });

    test('toSnapshot carries the identifying product facts', () async {
      final saved = await api.savePersonal(entry('e-1'));
      final snapshot = saved.toSnapshot();
      expect(snapshot.productId, const ProductId('e-1'));
      expect(snapshot.name, 'Milk');
      expect(snapshot.barcode, '4006381333931');
      expect(snapshot.category, 'dairy');
      expect(snapshot.unit, 'l');
    });
  });

  group('barcode lookup precedence', () {
    test('the personal registry wins over global and external', () async {
      final external = provider(
        found: {'4006381333931': entry('ext-1', name: 'External milk')},
      );
      api = FirestoreCatalogueApi.withRegistry(
        firestore,
        CatalogueLookupRegistry([external]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );
      await firestore.collection('products').doc('global-1').set({
        'id': 'global-1',
        'userId': 'global',
        'isGlobal': true,
        'name': 'Global milk',
        'barcode': '4006381333931',
      });
      await api.savePersonal(entry('e-1', barcode: '4006381333931'));

      final outcome = await api.lookupBarcode('4006381333931', ownerId: owner);

      expect(outcome, isA<CatalogueLookupFound>());
      final found = outcome as CatalogueLookupFound;
      expect(found.entry.id, 'e-1');
      expect(external.lookupCalls, isEmpty);
    });

    test('the global registry answers when the owner has no match', () async {
      await firestore.collection('products').doc('global-1').set({
        'id': 'global-1',
        'userId': 'global',
        'isGlobal': true,
        'name': 'Global milk',
        'barcode': '4006381333931',
      });

      final outcome = await api.lookupBarcode('4006381333931', ownerId: owner);

      expect(outcome, isA<CatalogueLookupFound>());
      expect((outcome as CatalogueLookupFound).entry.id, 'global-1');
      expect((outcome).entry.ownerId, const OwnerId('global'));
    });

    test('an external provider answers when the registries do not', () async {
      final external = provider(
        found: {'4006381333931': entry('ext-1', name: 'External milk')},
      );
      api = FirestoreCatalogueApi.withRegistry(
        firestore,
        CatalogueLookupRegistry([external]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );

      final outcome = await api.lookupBarcode('4006381333931');

      expect(outcome, isA<CatalogueLookupFound>());
      expect((outcome as CatalogueLookupFound).entry.name, 'External milk');
    });

    test('an unreachable provider reports unavailable honestly', () async {
      api = FirestoreCatalogueApi.withRegistry(
        firestore,
        CatalogueLookupRegistry([provider(unavailable: true)]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );

      expect(
        await api.lookupBarcode('4006381333931'),
        isA<CatalogueLookupUnavailable>(),
      );
    });
  });

  group('the lookup registry across providers', () {
    test('the first provider that knows the barcode wins', () async {
      final first = provider(found: {'1': entry('a', name: 'First')});
      final second = provider(found: {'1': entry('b', name: 'Second')});
      final registry = CatalogueLookupRegistry([first, second]);

      final outcome = await registry.lookupBarcode('1');

      expect((outcome as CatalogueLookupFound).entry.name, 'First');
      expect(second.lookupCalls, isEmpty);
    });

    test('providers that all answer unknown give not found', () async {
      final registry = CatalogueLookupRegistry([
        provider(found: const {}),
        provider(found: const {}),
      ]);

      expect(await registry.lookupBarcode('1'), isA<CatalogueLookupNotFound>());
    });

    test(
      'one unreachable provider makes the honest answer unavailable',
      () async {
        final registry = CatalogueLookupRegistry([
          provider(found: const {}),
          provider(unavailable: true),
        ]);

        expect(
          await registry.lookupBarcode('1'),
          isA<CatalogueLookupUnavailable>(),
        );
      },
    );

    test('a later find beats an earlier unavailability', () async {
      final registry = CatalogueLookupRegistry([
        provider(unavailable: true),
        provider(found: {'1': entry('b', name: 'Second')}),
      ]);

      expect(await registry.lookupBarcode('1'), isA<CatalogueLookupFound>());
    });
  });

  group('the global publication gate', () {
    test('a valid unique candidate publishes to the global registry', () async {
      final outcome = await api.submitGlobalCandidate(
        entry('cand-1', barcode: '4006381333931'),
      );

      expect(outcome, isA<GlobalPublicationApproved>());
      final approved = outcome as GlobalPublicationApproved;
      expect(approved.published.ownerId, const OwnerId('global'));

      final doc = await firestore.collection('products').doc('cand-1').get();
      expect(doc.exists, true);
      final data = doc.data()!;
      expect(data['isGlobal'], true);
      expect(data['userId'], 'global');
      expect(data['name'], 'Milk');
      expect(data['barcode'], '4006381333931');
      expect(data['schemaVersion'], 1);
    });

    test('a duplicate barcode is rejected and never written', () async {
      api = FirestoreCatalogueApi.withRegistry(
        firestore,
        CatalogueLookupRegistry([
          provider(
            found: {'4006381333931': entry('known-1', name: 'Known milk')},
          ),
        ]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );

      final outcome = await api.submitGlobalCandidate(
        entry('cand-1', barcode: '4006381333931'),
      );

      expect(outcome, isA<GlobalPublicationDuplicateFound>());
      final duplicate = outcome as GlobalPublicationDuplicateFound;
      expect(duplicate.providerId, 'fake-lookup');
      expect(duplicate.existing.name, 'Known milk');
      expect(
        (await firestore.collection('products').doc('cand-1').get()).exists,
        isFalse,
      );
    });

    test(
      'an unavailable duplicate check keeps the candidate unpublished',
      () async {
        api = FirestoreCatalogueApi.withRegistry(
          firestore,
          CatalogueLookupRegistry([provider(unavailable: true)]),
          clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
        );

        final outcome = await api.submitGlobalCandidate(
          entry('cand-1', barcode: '4006381333931'),
        );

        expect(outcome, isA<GlobalPublicationVerificationUnavailable>());
        expect(
          (outcome as GlobalPublicationVerificationUnavailable).providerId,
          'fake-lookup',
        );
        expect(
          (await firestore.collection('products').doc('cand-1').get()).exists,
          isFalse,
        );
      },
    );

    test(
      'a known duplicate beats another provider being unavailable',
      () async {
        api = FirestoreCatalogueApi.withRegistry(
          firestore,
          CatalogueLookupRegistry([
            provider(unavailable: true),
            provider(
              found: {'4006381333931': entry('known-1', name: 'Known milk')},
            ),
          ]),
          clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
        );

        expect(
          await api.submitGlobalCandidate(
            entry('cand-1', barcode: '4006381333931'),
          ),
          isA<GlobalPublicationDuplicateFound>(),
        );
      },
    );

    test('a blank name is rejected before any provider is asked', () async {
      final external = provider(unavailable: true);
      api = FirestoreCatalogueApi.withRegistry(
        firestore,
        CatalogueLookupRegistry([external]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );

      final outcome = await api.submitGlobalCandidate(entry('c-1', name: ' '));

      expect(outcome, isA<GlobalPublicationRejected>());
      expect(external.lookupCalls, isEmpty);
      expect(
        (await firestore.collection('products').doc('c-1').get()).exists,
        isFalse,
      );
    });

    test('a malformed barcode is rejected', () async {
      final outcome = await api.submitGlobalCandidate(
        entry('c-1', barcode: 'not-a-barcode'),
      );

      expect(outcome, isA<GlobalPublicationRejected>());
      expect(
        (await firestore.collection('products').doc('c-1').get()).exists,
        isFalse,
      );
    });

    test('a candidate without a barcode needs no duplicate check', () async {
      api = FirestoreCatalogueApi.withRegistry(
        firestore,
        CatalogueLookupRegistry([provider(unavailable: true)]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );

      final outcome = await api.submitGlobalCandidate(
        entry('c-1', barcode: null),
      );

      expect(outcome, isA<GlobalPublicationApproved>());
    });
  });
}
