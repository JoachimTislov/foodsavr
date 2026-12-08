import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/repositories/product_repository.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _MockFirestore extends Mock implements FirebaseFirestore {}

// ignore: subtype_of_sealed_class
class _MockCollectionReference extends Mock
    implements CollectionReference<Map<String, dynamic>> {}

// ignore: subtype_of_sealed_class
class _MockDocumentReference extends Mock
    implements DocumentReference<Map<String, dynamic>> {}

class _MockWriteBatch extends Mock implements WriteBatch {}

void main() {
  final created = DateTime.utc(2026, 1, 2, 3, 4, 5);
  final now = DateTime.utc(2026, 12, 8, 10, 30);
  late _MockFirestore firestore;
  late _MockDocumentReference document;
  late ProductRepository repository;
  final written = <Map<String, dynamic>>[];

  setUpAll(() {
    registerFallbackValue(_MockDocumentReference());
    registerFallbackValue(<String, dynamic>{});
  });

  setUp(() {
    written.clear();
    firestore = _MockFirestore();
    final products = _MockCollectionReference();
    document = _MockDocumentReference();
    when(() => firestore.collection('products')).thenReturn(products);
    when(products.doc).thenReturn(document);
    when(() => products.doc(any())).thenReturn(document);
    when(() => document.id).thenReturn('generated');
    when(() => document.set(any())).thenAnswer((call) async {
      written.add(call.positionalArguments.first as Map<String, dynamic>);
    });
    when(() => document.update(any())).thenAnswer((call) async {
      written.add(call.positionalArguments.first as Map<String, Object?>);
    });
    repository = ProductRepository(
      firestore,
      SyncStatus(Logger(level: Level.off)),
    );
  });

  const draft = Product(id: '', name: 'Milk', description: '', userId: 'u');

  test('a new product gets its creation and update time in UTC', () async {
    final saved = await withClock(
      Clock.fixed(now.toLocal()),
      () => repository.add(draft),
    );

    expect(saved.createdAt, now);
    expect(saved.updatedAt, now);
    expect(saved.createdAt!.isUtc, isTrue);
    expect(written.single['createdAt'], '2026-12-08T10:30:00.000Z');
    expect(written.single['updatedAt'], '2026-12-08T10:30:00.000Z');
  });

  test('a new document never keeps a creation time from its draft', () async {
    final saved = await withClock(
      Clock.fixed(now),
      () => repository.add(draft.copyWith(createdAt: created)),
    );

    expect(saved.createdAt, now);
  });

  test('an edit changes the update time only', () async {
    final stored = draft.copyWith(
      id: 'milk',
      createdAt: created,
      updatedAt: created,
    );

    await withClock(
      Clock.fixed(now),
      () => repository.update(stored.copyWith(createdAt: now)),
    );

    expect(written.single.containsKey('createdAt'), isFalse);
    expect(written.single['updatedAt'], '2026-12-08T10:30:00.000Z');
  });

  test('a stock change updates the update time', () async {
    final batch = _MockWriteBatch();
    final owners = _MockCollectionReference();
    when(() => firestore.collection('owners')).thenReturn(owners);
    final owner = _MockDocumentReference();
    when(() => owners.doc('u')).thenReturn(owner);
    when(() => owner.collection('rawEvents')).thenReturn(owners);
    when(firestore.batch).thenReturn(batch);
    when(batch.commit).thenAnswer((_) async {});

    await withClock(
      Clock.fixed(now),
      () => repository.updateStock('u', draft.copyWith(id: 'milk'), const []),
    );

    final fields =
        verify(
              () => batch.update<Map<String, dynamic>>(document, captureAny()),
            ).captured.single
            as Map<String, dynamic>;
    expect(fields['updatedAt'], '2026-12-08T10:30:00.000Z');
    expect(fields.containsKey('createdAt'), isFalse);
  });
}
