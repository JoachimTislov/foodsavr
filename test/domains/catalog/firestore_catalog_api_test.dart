import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/src/catalog_path_migration.dart';
import 'package:foodsavr/domains/catalog/src/firestore_catalog_api.dart';
import 'package:foodsavr/platform/storage/domain_migration_markers.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

import '../rule_gated_firestore.dart';
import 'helpers.dart';

void main() {
  group('openFoodFactsContributeUri', () {
    test('includes the barcode on the public add page', () {
      expect(
        openFoodFactsContributeUri(barcode: '4006381333931').toString(),
        'https://world.openfoodfacts.org/cgi/product.pl?type=add&code=4006381333931',
      );
    });

    test('omits code when there is no barcode', () {
      expect(
        openFoodFactsContributeUri().toString(),
        'https://world.openfoodfacts.org/cgi/product.pl?type=add',
      );
    });
  });

  late FakeFirebaseFirestore firestore;
  late FirestoreCatalogApi api;

  setUp(() {
    firestore = FakeFirebaseFirestore();
    api = FirestoreCatalogApi.withRegistry(
      firestore,
      CatalogLookupRegistry([]),
      clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
    );
  });

  group('personal CRUD', () {
    test('saves under owners/{ownerId}/catalog in the rules shape', () async {
      await api.savePersonal(entry('e-1', barcode: '4006381333931'));

      final doc = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('catalog')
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

    test('assigns a Firestore id when the entry id is blank', () async {
      final saved = await api.savePersonal(entry(''));

      expect(saved.id, isNotEmpty);
      final docs = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('catalog')
          .get();
      expect(docs.docs, hasLength(1));
      expect(docs.docs.single.id, saved.id);
      expect(docs.docs.single.data()['id'], saved.id);
      final data = docs.docs.single.data();
      expect(data.containsKey('expiries'), isFalse);
      expect(data.containsKey('nonExpiringQuantity'), isFalse);
      expect(data.containsKey('quantity'), isFalse);
      expect(await api.getPersonal(owner, saved.id), saved);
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
                .collection('catalog')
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
      api = FirestoreCatalogApi.withRegistry(
        firestore,
        CatalogLookupRegistry([external]),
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

      expect(outcome, isA<CatalogLookupFound>());
      final found = outcome as CatalogLookupFound;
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

      expect(outcome, isA<CatalogLookupFound>());
      expect((outcome as CatalogLookupFound).entry.id, 'global-1');
      expect((outcome).entry.ownerId, const OwnerId('global'));
    });

    test('listGlobal lists the shared registry, name first', () async {
      Future<void> seedGlobal(String id, String name, {String? description}) =>
          firestore.collection('products').doc(id).set({
            'id': id,
            'userId': 'global',
            'isGlobal': true,
            'name': name,
            'description': ?description,
          });

      await seedGlobal('z-1', 'Zucchini');
      await seedGlobal('a-1', 'Apples', description: 'Fresh and crisp');
      // A personal entry of the same owner never leaks into the listing.
      await api.savePersonal(entry('mine', name: 'My private milk'));

      final listed = await api.listGlobal();

      expect(listed.map((e) => e.id), ['a-1', 'z-1']);
      expect(listed.first.ownerId, const OwnerId('global'));
      // A legacy global document's descriptive text reads as notes.
      expect(listed.first.notes, 'Fresh and crisp');
    });

    test('an external provider answers when the registries do not', () async {
      final external = provider(
        found: {'4006381333931': entry('ext-1', name: 'External milk')},
      );
      api = FirestoreCatalogApi.withRegistry(
        firestore,
        CatalogLookupRegistry([external]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );

      final outcome = await api.lookupBarcode('4006381333931');

      expect(outcome, isA<CatalogLookupFound>());
      expect((outcome as CatalogLookupFound).entry.name, 'External milk');
    });

    test('an unreachable provider reports unavailable honestly', () async {
      api = FirestoreCatalogApi.withRegistry(
        firestore,
        CatalogLookupRegistry([provider(unavailable: true)]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );

      expect(
        await api.lookupBarcode('4006381333931'),
        isA<CatalogLookupUnavailable>(),
      );
    });
  });

  group('the lookup registry across providers', () {
    test('the first provider that knows the barcode wins', () async {
      final first = provider(found: {'1': entry('a', name: 'First')});
      final second = provider(found: {'1': entry('b', name: 'Second')});
      final registry = CatalogLookupRegistry([first, second]);

      final outcome = await registry.lookupBarcode('1');

      expect((outcome as CatalogLookupFound).entry.name, 'First');
      expect(second.lookupCalls, isEmpty);
    });

    test('providers that all answer unknown give not found', () async {
      final registry = CatalogLookupRegistry([
        provider(found: const {}),
        provider(found: const {}),
      ]);

      expect(await registry.lookupBarcode('1'), isA<CatalogLookupNotFound>());
    });

    test(
      'one unreachable provider makes the honest answer unavailable',
      () async {
        final registry = CatalogLookupRegistry([
          provider(found: const {}),
          provider(unavailable: true),
        ]);

        expect(
          await registry.lookupBarcode('1'),
          isA<CatalogLookupUnavailable>(),
        );
      },
    );

    test('a later find beats an earlier unavailability', () async {
      final registry = CatalogLookupRegistry([
        provider(unavailable: true),
        provider(found: {'1': entry('b', name: 'Second')}),
      ]);

      expect(await registry.lookupBarcode('1'), isA<CatalogLookupFound>());
    });
  });

  group('the global publication gate', () {
    test('a valid unique candidate queues for admin review', () async {
      final outcome = await api.submitGlobalCandidate(
        entry('cand-1', barcode: '4006381333931'),
      );

      expect(outcome, isA<GlobalPublicationPendingReview>());
      final pending = outcome as GlobalPublicationPendingReview;
      expect(pending.candidate.status, CatalogCandidateStatus.pending);
      expect(pending.candidate.entry.ownerId, owner);

      final queued = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('candidates')
          .doc('cand-1')
          .get();
      expect(queued.exists, true);
      expect(queued.data()!['status'], 'pending');
      expect(queued.data()!['name'], 'Milk');

      final published = await firestore
          .collection('products')
          .doc('cand-1')
          .get();
      expect(published.exists, isFalse);
    });

    test('a duplicate barcode is rejected and never written', () async {
      api = FirestoreCatalogApi.withRegistry(
        firestore,
        CatalogLookupRegistry([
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
        api = FirestoreCatalogApi.withRegistry(
          firestore,
          CatalogLookupRegistry([provider(unavailable: true)]),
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
        final queued = await firestore
            .collection('owners')
            .doc(owner.value)
            .collection('candidates')
            .doc('cand-1')
            .get();
        expect(queued.data()!['status'], 'unverified');
      },
    );

    test(
      'a known duplicate beats another provider being unavailable',
      () async {
        api = FirestoreCatalogApi.withRegistry(
          firestore,
          CatalogLookupRegistry([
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
      api = FirestoreCatalogApi.withRegistry(
        firestore,
        CatalogLookupRegistry([external]),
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
      api = FirestoreCatalogApi.withRegistry(
        firestore,
        CatalogLookupRegistry([provider(unavailable: true)]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );

      final outcome = await api.submitGlobalCandidate(
        entry('c-1', barcode: null),
      );

      expect(outcome, isA<GlobalPublicationPendingReview>());
      expect(
        (await firestore.collection('products').doc('c-1').get()).exists,
        isFalse,
      );
    });

    test('a barcode already in the global registry is a duplicate', () async {
      await firestore.collection('products').doc('global-1').set({
        'id': 'global-1',
        'userId': 'global',
        'isGlobal': true,
        'name': 'Global milk',
        'barcode': '4006381333931',
      });

      final outcome = await api.submitGlobalCandidate(
        entry('cand-1', barcode: '4006381333931'),
      );

      expect(outcome, isA<GlobalPublicationDuplicateFound>());
      expect((outcome as GlobalPublicationDuplicateFound).providerId, 'global');
      expect(
        (await firestore
                .collection('owners')
                .doc(owner.value)
                .collection('candidates')
                .doc('cand-1')
                .get())
            .exists,
        isFalse,
      );
    });
  });

  group('admin review of global candidates', () {
    const reviewer = OwnerId('admin-user');

    test('an admin publishes a queued candidate', () async {
      await api.submitGlobalCandidate(entry('cand-1'));

      final outcome = await api.reviewCandidate(
        owner,
        'cand-1',
        approve: true,
        reviewer: reviewer,
      );

      expect(outcome, isA<GlobalPublicationApproved>());
      final published = (outcome as GlobalPublicationApproved).published;
      expect(published.ownerId, const OwnerId('global'));

      final doc = await firestore.collection('products').doc('cand-1').get();
      expect(doc.data()!['isGlobal'], true);
      expect(doc.data()!['userId'], 'global');

      final queued = await firestore
          .collection('owners')
          .doc(owner.value)
          .collection('candidates')
          .doc('cand-1')
          .get();
      expect(queued.data()!['status'], 'approved');
      expect(queued.data()!['reviewedBy'], reviewer.value);
    });

    test('an admin rejection stays unpublished', () async {
      await api.submitGlobalCandidate(entry('cand-1'));

      final outcome = await api.reviewCandidate(
        owner,
        'cand-1',
        approve: false,
        reviewer: reviewer,
      );

      expect(outcome, isA<GlobalPublicationRejected>());
      expect(
        (await firestore.collection('products').doc('cand-1').get()).exists,
        isFalse,
      );
      expect(
        (await firestore
                .collection('owners')
                .doc(owner.value)
                .collection('candidates')
                .doc('cand-1')
                .get())
            .data()!['status'],
        'rejected',
      );
    });

    test('approval re-runs the duplicate gate', () async {
      await api.submitGlobalCandidate(entry('cand-1'));
      api = FirestoreCatalogApi.withRegistry(
        firestore,
        CatalogLookupRegistry([
          provider(
            found: {'4006381333931': entry('known-1', name: 'Known milk')},
          ),
        ]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );

      final outcome = await api.reviewCandidate(
        owner,
        'cand-1',
        approve: true,
        reviewer: reviewer,
      );

      expect(outcome, isA<GlobalPublicationDuplicateFound>());
      expect(
        (await firestore.collection('products').doc('cand-1').get()).exists,
        isFalse,
      );
    });

    test('an unreachable check on approval stays unpublished', () async {
      await api.submitGlobalCandidate(entry('cand-1'));
      api = FirestoreCatalogApi.withRegistry(
        firestore,
        CatalogLookupRegistry([provider(unavailable: true)]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );

      final outcome = await api.reviewCandidate(
        owner,
        'cand-1',
        approve: true,
        reviewer: reviewer,
      );

      expect(outcome, isA<GlobalPublicationVerificationUnavailable>());
      expect(
        (await firestore.collection('products').doc('cand-1').get()).exists,
        isFalse,
      );
    });

    test('the review queue lists pending and unverified only', () async {
      await firestore.doc('roles/admins').set({reviewer.value: true});
      await api.submitGlobalCandidate(entry('cand-1'));
      api = FirestoreCatalogApi.withRegistry(
        firestore,
        CatalogLookupRegistry([provider(unavailable: true)]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      );
      await api.submitGlobalCandidate(
        entry('cand-2', barcode: '4006381333932'),
      );
      await FirestoreCatalogApi.withRegistry(
        firestore,
        CatalogLookupRegistry([]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
      ).reviewCandidate(owner, 'cand-1', approve: false, reviewer: reviewer);

      final queued = await api.listReviewQueue();

      expect(queued.map((c) => c.id), ['cand-2']);
      expect(queued.single.status, CatalogCandidateStatus.unverified);
      expect(await api.canReviewGlobalCandidates(reviewer), isTrue);
      expect(await api.canReviewGlobalCandidates(owner), isFalse);
    });
  });

  group('legacy catalogue rules fallback (#897)', () {
    test(
      'personal CRUD and barcode lookup fall back to catalogue when catalog denies permission',
      () async {
        final gated = RuleGatedFirestore(firestore, (op, path, data) {
          if (path == 'owners/${owner.value}/catalog' ||
              path.startsWith('owners/${owner.value}/catalog/')) {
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
        final laggingApi = FirestoreCatalogApi.withRegistry(
          gated,
          CatalogLookupRegistry([]),
          clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
          store: store,
        );

        final saved = await laggingApi.savePersonal(
          entry('', barcode: '4006381333931'),
        );
        expect(saved.id, isNotEmpty);
        expect(
          await scope.getBool(DomainMigrationMarkers.catalogPath),
          isFalse,
        );

        final legacyDoc = await firestore
            .collection('owners')
            .doc(owner.value)
            .collection('catalogue')
            .doc(saved.id)
            .get();
        expect(legacyDoc.exists, isTrue);

        expect(await laggingApi.getPersonal(owner, saved.id), saved);
        expect((await laggingApi.listPersonal(owner)).map((e) => e.id), [
          saved.id,
        ]);

        final lookup = await laggingApi.lookupBarcode(
          '4006381333931',
          ownerId: owner,
        );
        expect(lookup, isA<CatalogLookupFound>());
        expect((lookup as CatalogLookupFound).entry.id, saved.id);

        await laggingApi.deletePersonal(owner, saved.id);
        expect(await laggingApi.getPersonal(owner, saved.id), isNull);
      },
    );

    test(
      'reads and deletes bridge unmigrated catalogue entries after catalog rules catch up',
      () async {
        await firestore
            .collection('owners')
            .doc(owner.value)
            .collection('catalogue')
            .doc('legacy-1')
            .set(
              FirestoreCatalogApi.personalJson(
                entry(
                  'legacy-1',
                  name: 'Legacy Milk',
                  barcode: '4006381333931',
                ),
              ),
            );
        await firestore
            .collection('owners')
            .doc(owner.value)
            .collection('catalogue')
            .doc('both-1')
            .set(
              FirestoreCatalogApi.personalJson(
                entry('both-1', name: 'Stale Bread', barcode: '4006381333932'),
              ),
            );
        await api.savePersonal(
          entry('both-1', name: 'Fresh Bread', barcode: '4006381333932'),
        );

        expect((await api.getPersonal(owner, 'legacy-1'))?.name, 'Legacy Milk');
        expect((await api.getPersonal(owner, 'both-1'))?.name, 'Fresh Bread');

        final listed = await api.listPersonal(owner);
        expect(
          {for (final e in listed) e.id: e.name},
          {'both-1': 'Fresh Bread', 'legacy-1': 'Legacy Milk'},
        );

        final found = await api.lookupBarcode('4006381333931', ownerId: owner);
        expect(found, isA<CatalogLookupFound>());
        expect((found as CatalogLookupFound).entry.id, 'legacy-1');

        await api.deletePersonal(owner, 'legacy-1');
        expect(await api.getPersonal(owner, 'legacy-1'), isNull);
      },
    );

    test(
      'rethrows permission-denied when both catalog and catalogue deny writes',
      () async {
        final gated = RuleGatedFirestore(firestore, (op, path, data) {
          if (op == 'set' &&
              (path.startsWith('owners/${owner.value}/catalog/') ||
                  path.startsWith('owners/${owner.value}/catalogue/'))) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
            );
          }
        });
        final deniedApi = FirestoreCatalogApi.withRegistry(
          gated,
          CatalogLookupRegistry([]),
          clock: Clock.fixed(DateTime.utc(2026, 12, 10, 8)),
        );

        await expectLater(
          deniedApi.savePersonal(entry('e-1')),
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
      'rejects personal reads, lists, lookups, and deletes when both paths deny permission',
      () async {
        final gated = RuleGatedFirestore(firestore, (op, path, data) {
          final canonical =
              path == 'owners/${owner.value}/catalog' ||
              path.startsWith('owners/${owner.value}/catalog/');
          final legacy =
              path == 'owners/${owner.value}/catalogue' ||
              path.startsWith('owners/${owner.value}/catalogue/');
          if (canonical || legacy) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
            );
          }
        });
        final deniedApi = FirestoreCatalogApi.withRegistry(
          gated,
          CatalogLookupRegistry([]),
        );
        final denied = throwsA(
          isA<FirebaseException>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          ),
        );

        await expectLater(deniedApi.listPersonal(owner), denied);
        await expectLater(deniedApi.getPersonal(owner, 'e-1'), denied);
        await expectLater(
          deniedApi.lookupBarcode('4006381333931', ownerId: owner),
          denied,
        );
        await expectLater(deniedApi.deletePersonal(owner, 'e-1'), denied);
      },
    );

    test(
      'tolerates denied legacy reads after catalog rules catch up',
      () async {
        final gated = RuleGatedFirestore(firestore, (op, path, data) {
          if ((op == 'get' || op == 'list') &&
              path.startsWith('owners/${owner.value}/catalogue')) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
            );
          }
        });
        final currentApi = FirestoreCatalogApi.withRegistry(
          gated,
          CatalogLookupRegistry([]),
        );
        await currentApi.savePersonal(entry('e-1', barcode: '4006381333931'));

        expect(await currentApi.getPersonal(owner, 'e-1'), isNotNull);
        expect((await currentApi.listPersonal(owner)).map((e) => e.id), [
          'e-1',
        ]);
        expect(
          await currentApi.lookupBarcode('4006381333931', ownerId: owner),
          isA<CatalogLookupFound>(),
        );
        await currentApi.deletePersonal(owner, 'e-1');
        expect(await currentApi.getPersonal(owner, 'e-1'), isNull);
      },
    );

    test(
      'rethrows non-permission errors without trying the legacy path',
      () async {
        var legacyTouched = false;
        final gated = RuleGatedFirestore(firestore, (op, path, data) {
          if (path.contains('/${CatalogPathMigration.legacyCollection}')) {
            legacyTouched = true;
          }
          if (path.startsWith('owners/${owner.value}/catalog')) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'unavailable',
            );
          }
        });
        final failingApi = FirestoreCatalogApi.withRegistry(
          gated,
          CatalogLookupRegistry([]),
        );

        await expectLater(
          failingApi.savePersonal(entry('e-1')),
          throwsA(
            isA<FirebaseException>().having(
              (e) => e.code,
              'code',
              'unavailable',
            ),
          ),
        );
        expect(legacyTouched, isFalse);
        expect(
          (await firestore
                  .collection('owners')
                  .doc(owner.value)
                  .collection('catalogue')
                  .get())
              .docs,
          isEmpty,
        );
      },
    );

    test(
      'the canonical entry wins over a stale legacy entry with the same barcode',
      () async {
        await firestore
            .collection('owners')
            .doc(owner.value)
            .collection('catalogue')
            .doc('legacy-1')
            .set(
              FirestoreCatalogApi.personalJson(
                entry('legacy-1', name: 'Old Milk', barcode: '4006381333931'),
              ),
            );
        await api.savePersonal(
          entry('canonical-1', name: 'New Milk', barcode: '4006381333931'),
        );

        final found = await api.lookupBarcode('4006381333931', ownerId: owner);
        expect(found, isA<CatalogLookupFound>());
        expect((found as CatalogLookupFound).entry.id, 'canonical-1');
      },
    );
  });
}
