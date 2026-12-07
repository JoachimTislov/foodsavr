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

class _Document extends Mock
    implements DocumentReference<Map<String, dynamic>> {}

class _Query extends Mock implements Query<Map<String, dynamic>> {}

class _Snapshot extends Mock implements QuerySnapshot<Map<String, dynamic>> {}

class _Doc extends Mock
    implements QueryDocumentSnapshot<Map<String, dynamic>> {}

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
  ReceiptRepository repositoryWithDocs(List<Map<String, dynamic>> documents) {
    final firestore = _Firestore();
    final owners = _Collection();
    final owner = _Document();
    final inbox = _Collection();
    final query = _Query();
    final snapshot = _Snapshot();
    when(() => firestore.collection('owners')).thenReturn(owners);
    when(() => owners.doc('user-1')).thenReturn(owner);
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
      final purchased = DateTime(2026, 12, 1, 10, 0);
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
        _rawDoc('user-1', part),
        _rawDoc('user-1', completed),
      ]);

      final listed = await repo.list('user-1');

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
      final purchased = DateTime(2026, 12, 1, 10, 0);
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
        _rawDoc('user-1', partOne),
        _rawDoc('user-1', partTwo),
      ]);

      final listed = await repo.list('user-1');

      expect(listed, hasLength(1));
      expect(listed.single.id, ReceiptRecord.idFor(receipt));
      expect(listed.single.productIds, ['prod-1', 'prod-2']);
      expect(listed.single.itemCount, 2);
      expect(listed.single.lines, [0, 1]);
    },
  );
}
