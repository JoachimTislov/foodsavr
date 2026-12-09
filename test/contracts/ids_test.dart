import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

void main() {
  final ids = <String, Object Function(String)>{
    'OwnerId': OwnerId.new,
    'ProductId': ProductId.new,
    'InventoryEntryId': InventoryEntryId.new,
    'ListEntryId': ListEntryId.new,
    'OperationId': OperationId.new,
  };

  test('every ID serializes to its plain string and back', () {
    for (final MapEntry(key: type, value: create) in ids.entries) {
      final dynamic id = create('abc-123');

      expect(id.toJson(), 'abc-123', reason: type);
    }
  });

  test('an ID equals another of the same type and value', () {
    for (final create in ids.values) {
      expect(create('x'), create('x'));
      expect(create('x'), isNot(create('y')));
      expect({create('x'), create('x')}, hasLength(1));
    }
  });

  test('IDs of different types never equal each other', () {
    final sameValue = [for (final create in ids.values) create('x')];

    expect(sameValue.toSet(), hasLength(ids.length));
    expect(ProductId('x'), isNot(OwnerId('x')));
  });

  test('an empty ID is rejected when read from JSON', () {
    expect(() => OwnerId.fromJson(''), throwsA(isA<FormatException>()));
    expect(() => OperationId.fromJson(''), throwsA(isA<FormatException>()));
    expect(OwnerId.fromJson('x').value, 'x');
  });
}
