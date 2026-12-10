// The Firestore classes are sealed but mocking them is the only seam here.
// ignore_for_file: subtype_of_sealed_class
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/repositories/receipt_repository.dart';
import 'package:mocktail/mocktail.dart';
import 'package:receipt_recognition/receipt_recognition.dart';
import 'package:receipt_recognition/src/services/ocr/receipt_text_line.dart';

class _Firestore extends Mock implements FirebaseFirestore {}

class _Collection extends Mock
    implements CollectionReference<Map<String, dynamic>> {}

class _Query extends Mock implements Query<Map<String, dynamic>> {}

class _Snapshot extends Mock implements QuerySnapshot<Map<String, dynamic>> {}

class _Doc extends Mock
    implements QueryDocumentSnapshot<Map<String, dynamic>> {}

/// A document that records and refuses every write, so a test can prove
/// `create` never even tries to write a raw event.
class _Document extends Mock
    implements DocumentReference<Map<String, dynamic>> {
  final List<Object?> writes = [];

  @override
  Future<void> set(Object? data, [SetOptions? options]) {
    writes.add(data);
    throw StateError('rawEvents is create-only and no longer written');
  }
}

class _DocSnapshot extends Mock
    implements DocumentSnapshot<Map<String, dynamic>> {}

RecognizedReceipt _receipt(List<String> names, {required DateTime purchased}) =>
    RecognizedReceipt(
      positions: [
        for (final name in names)
          RecognizedPosition(
            product: RecognizedProduct(
              line: const ReceiptTextLine(),
              value: name,
            ),
            price: RecognizedPrice(line: const ReceiptTextLine(), value: 1.0),
            timestamp: purchased,
            operation: Operation.none,
          ),
      ],
      timestamp: purchased,
      store: RecognizedStore(line: const ReceiptTextLine(), value: 'REMA 1000'),
      purchaseDate: RecognizedPurchaseDate(
        line: const ReceiptTextLine(),
        value: purchased,
      ),
    );

Map<String, dynamic> _rawDoc(String userId, ReceiptRecord record) => {
  'id': record.id,
  'ownerId': userId,
  'source': 'receipt',
  'provider': record.provider,
  'externalId': record.externalId,
  'occurredAt': Timestamp.fromDate(record.occurredAt),
  'payload': record.payload,
  'schemaVersion': 1,
};

void main() {
  const userId = 'user-1';
  final purchased = DateTime(2026, 12, 1, 10, 0);

  /// A repository whose legacy store answers `list` with [documents]; the
  /// `partsOf` query and document reads stay unstubbed, so every other
  /// legacy read throws and the repository has to tolerate it.
  ReceiptRepository repositoryWithDocs(List<Map<String, dynamic>> documents) {
    final firestore = _Firestore();
    final owners = _Collection();
    final owner = _Document();
    final inbox = _Collection();
    final query = _Query();
    final snapshot = _Snapshot();
    when(() => firestore.collection('owners')).thenReturn(owners);
    when(() => owners.doc(userId)).thenReturn(owner);
    when(() => owner.collection('rawEvents')).thenReturn(inbox);
    when(() => inbox.where('source', isEqualTo: 'receipt')).thenReturn(query);
    when(query.get).thenAnswer((_) async => snapshot);
    final docs = [
      for (final data in documents)
        () {
          final doc = _Doc();
          when(doc.data).thenReturn(data);
          return doc;
        }(),
    ];
    when(() => snapshot.docs).thenReturn(docs);
    return ReceiptRepository(firestore);
  }

  test(
    'list shows a partially saved receipt followed by completion once with all saved products',
    () async {
      final receipt = _receipt(['Milk', 'Bread'], purchased: purchased);
      final part = ReceiptRecord.from(
        receipt,
        productIds: ['prod-1'],
        collectionId: 'inv-1',
        now: purchased,
        lines: const [0],
        part: true,
      );
      final completed = ReceiptRecord.from(
        receipt,
        productIds: ['prod-1', 'prod-2'],
        collectionId: 'inv-1',
        now: purchased.add(const Duration(minutes: 2)),
        lines: const [0, 1],
      );
      final repo = repositoryWithDocs([
        _rawDoc(userId, part),
        _rawDoc(userId, completed),
      ]);

      final listed = await repo.list(userId);

      expect(listed, hasLength(1));
      expect(listed.single.id, ReceiptRecord.idFor(receipt));
      expect(listed.single.isPart, isFalse);
      expect(listed.single.productIds, ['prod-1', 'prod-2']);
      expect(listed.single.itemCount, 2);
      expect(listed.single.lines, [0, 1]);
    },
  );

  test(
    'list consolidates multiple partial attempts for an incomplete receipt into one entry',
    () async {
      final receipt = _receipt(['Milk', 'Eggs', 'Bread'], purchased: purchased);
      final partOne = ReceiptRecord.from(
        receipt,
        productIds: ['prod-1'],
        collectionId: 'inv-1',
        now: purchased,
        lines: const [0],
        part: true,
      );
      final partTwo = ReceiptRecord.from(
        receipt,
        productIds: ['prod-2'],
        collectionId: 'inv-1',
        now: purchased.add(const Duration(minutes: 1)),
        lines: const [1],
        part: true,
      );
      final repo = repositoryWithDocs([
        _rawDoc(userId, partOne),
        _rawDoc(userId, partTwo),
      ]);

      final listed = await repo.list(userId);

      expect(listed, hasLength(1));
      expect(listed.single.id, ReceiptRecord.idFor(receipt));
      expect(listed.single.productIds, ['prod-1', 'prod-2']);
      expect(listed.single.itemCount, 2);
      expect(listed.single.lines, [0, 1]);
    },
  );

  group('create stays session-only (ADR 0013 D5, D9)', () {
    late _Firestore firestore;
    late _Collection inbox;
    late _Document doc;
    late _DocSnapshot docSnapshot;
    late ReceiptRepository repo;

    setUp(() {
      firestore = _Firestore();
      final owners = _Collection();
      final owner = _Document();
      inbox = _Collection();
      doc = _Document();
      docSnapshot = _DocSnapshot();
      when(() => firestore.collection('owners')).thenReturn(owners);
      when(() => owners.doc(userId)).thenReturn(owner);
      when(() => owner.collection('rawEvents')).thenReturn(inbox);
      when(() => inbox.doc(any())).thenReturn(doc);
      when(() => doc.get()).thenAnswer((_) async => docSnapshot);
      when(() => docSnapshot.exists).thenReturn(false);
      repo = ReceiptRepository(firestore);
    });

    test('create writes zero documents to rawEvents', () async {
      final receipt = _receipt(['Milk'], purchased: purchased);
      final created = ReceiptRecord.from(
        receipt,
        productIds: ['prod-1'],
        now: purchased,
      );

      expect(await repo.create(userId, created), isTrue);

      // The only legacy access is the read-only existence check; no write
      // of any kind reaches the collection.
      verify(() => inbox.doc(created.id)).called(greaterThanOrEqualTo(1));
      // No write of any kind reached the collection: a write attempt
      // would have thrown.
      expect(doc.writes, isEmpty);
    });

    test(
      'a receipt recorded this session is found and never re-recorded',
      () async {
        final receipt = _receipt(['Milk'], purchased: purchased);
        final created = ReceiptRecord.from(
          receipt,
          productIds: ['prod-1'],
          now: purchased,
        );
        expect(await repo.create(userId, created), isTrue);

        expect(await repo.exists(userId, created.id), isTrue);
        expect(await repo.create(userId, created), isFalse);
        expect(doc.writes, isEmpty);
      },
    );

    test('a receipt already in the legacy store is not re-recorded', () async {
      final receipt = _receipt(['Milk'], purchased: purchased);
      final created = ReceiptRecord.from(
        receipt,
        productIds: ['prod-1'],
        now: purchased,
      );
      when(() => docSnapshot.exists).thenReturn(true);

      expect(await repo.create(userId, created), isFalse);
      expect(await repo.exists(userId, created.id), isTrue);
      expect(doc.writes, isEmpty);
    });

    test('partsOf lists the session parts alongside the legacy ones', () async {
      final receipt = _receipt(['Milk', 'Bread'], purchased: purchased);
      final part = ReceiptRecord.from(
        receipt,
        productIds: ['prod-1'],
        now: purchased,
        lines: const [0],
        part: true,
      );
      expect(await repo.create(userId, part), isTrue);

      // The legacy partsOf query is not stubbed, so this read throws and
      // the repository answers with the session parts alone.
      final parts = await repo.partsOf(userId, ReceiptRecord.idFor(receipt));

      expect(parts, hasLength(1));
      expect(parts.single.productIds, ['prod-1']);
      expect(parts.single.lines, [0]);
      expect(parts.single.isPart, isTrue);
    });

    test('list merges the session records with the legacy documents', () async {
      final legacyReceipt = _receipt(['Milk', 'Eggs'], purchased: purchased);
      final legacyPart = ReceiptRecord.from(
        legacyReceipt,
        productIds: ['prod-1'],
        now: purchased,
        lines: const [0],
        part: true,
      );
      final query = _Query();
      final snapshot = _Snapshot();
      final legacyDoc = _Doc();
      when(() => inbox.where('source', isEqualTo: 'receipt')).thenReturn(query);
      when(query.get).thenAnswer((_) async => snapshot);
      when(() => snapshot.docs).thenReturn([legacyDoc]);
      when(legacyDoc.data).thenReturn(_rawDoc(userId, legacyPart));

      final sessionReceipt = _receipt(['Milk', 'Eggs'], purchased: purchased);
      final sessionPart = ReceiptRecord.from(
        sessionReceipt,
        productIds: ['prod-2'],
        now: purchased.add(const Duration(minutes: 1)),
        lines: const [1],
        part: true,
      );
      expect(await repo.create(userId, sessionPart), isTrue);

      final listed = await repo.list(userId);

      expect(listed, hasLength(1));
      expect(listed.single.productIds, ['prod-1', 'prod-2']);
      expect(listed.single.lines, [0, 1]);
      expect(doc.writes, isEmpty);
    });
  });
}
