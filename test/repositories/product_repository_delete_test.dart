import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/repositories/product_repository.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _Firestore extends Mock implements FirebaseFirestore {}

// ignore: subtype_of_sealed_class
class _Collection extends Mock
    implements CollectionReference<Map<String, dynamic>> {}

// ignore: subtype_of_sealed_class
class _Document extends Mock
    implements DocumentReference<Map<String, dynamic>> {}

void main() {
  test('deleting a missing product does not throw', () async {
    final firestore = _Firestore();
    final products = _Collection();
    final document = _Document();
    when(() => firestore.collection('products')).thenReturn(products);
    when(() => products.doc('gone')).thenReturn(document);
    when(document.get).thenThrow(
      FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
    );

    await ProductRepository(
      firestore,
      SyncStatus(Logger(level: Level.off)),
    ).delete('gone');
  });
}
