import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/shopping_text_item.dart';
import 'package:foodsavr/repositories/collection_repository.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:foodsavr/utils/collection_types.dart';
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
  late _MockDocumentReference document;
  late _MockFirestore firestore;
  late CollectionRepository repository;
  const list = Collection(
    id: 'list',
    name: 'Weekend',
    productIds: [],
    userId: 'user',
    type: CollectionType.shoppingList,
    textItems: {'text_1': ShoppingTextItem(name: 'Candles')},
  );

  setUpAll(() => registerFallbackValue(<Object, Object?>{}));

  setUp(() {
    firestore = _MockFirestore();
    final collections = _MockCollectionReference();
    document = _MockDocumentReference();
    when(() => firestore.collection('collections')).thenReturn(collections);
    when(() => collections.doc(any())).thenReturn(document);
    when(() => document.update(any())).thenAnswer((_) async {});
    repository = CollectionRepository(
      firestore,
      SyncStatus(Logger(level: Level.off)),
    );
  });

  Map<Object, Object?> written() =>
      verify(() => document.update(captureAny())).captured.single
          as Map<Object, Object?>;

  test('each free-text item is written on its own field path', () async {
    await repository.setTextItems('list', {
      'text_2': const ShoppingTextItem(name: 'Ice', quantity: 2),
    });

    expect(written(), {
      'textItems.text_2': {'name': 'Ice', 'quantity': 2},
    });
  });

  test('removing a free-text item deletes only its field', () async {
    await repository.removeTextItem('list', 'text_1');

    final changes = written();
    expect(changes.keys, ['textItems.text_1']);
    expect(changes.values.single, isA<FieldValue>());
  });

  test('stocking a free-text item is one batch', () async {
    final batch = _MockWriteBatch();
    when(() => firestore.batch()).thenReturn(batch);
    when(batch.commit).thenAnswer((_) async {});

    await repository.stockTextItem('list', 'text_1', 'inventory', 'product');

    final changes = verify(
      () => batch.update<Map<String, dynamic>>(document, captureAny()),
    ).captured.cast<Map<Object, Object?>>();
    expect(changes.map((c) => c.keys.toList()), [
      ['productIds', 'membershipRevision'],
      ['textItems.text_1'],
    ]);
    verify(batch.commit).called(1);
  });

  test('a rename never rewrites free-text items or membership', () async {
    await repository.update(list, metadataOnly: true);

    expect(
      written().keys,
      isNot(anyOf(contains('textItems'), contains('membershipRevision'))),
    );
  });
}
