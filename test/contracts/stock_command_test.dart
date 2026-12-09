import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

void main() {
  const owner = OwnerId('owner-1');
  final at = DateTime.utc(2026, 12, 9, 10, 15);
  const snapshot = ProductSnapshot(
    productId: ProductId('milk'),
    name: 'Milk',
    barcode: '7012345678901',
    category: 'dairy',
    unit: 'pcs',
  );
  const line = StockLine(product: snapshot, quantity: 2);
  const operation = OperationId('op-1');

  final commands = <String, StockCommand>{
    'add': AddStockCommand(
      operationId: operation,
      ownerId: owner,
      lines: const [line],
      occurredAt: at,
    ),
    'consume': ConsumeStockCommand(
      operationId: operation,
      ownerId: owner,
      lines: const [line],
      occurredAt: at,
    ),
    'discard': DiscardStockCommand(
      operationId: operation,
      ownerId: owner,
      lines: const [line],
      occurredAt: at,
    ),
  };

  group('product snapshot', () {
    test('round-trips through JSON', () {
      final restored = ProductSnapshot.fromJson(snapshot.toJson());

      expect(restored, snapshot);
      expect(restored.toJson(), snapshot.toJson());
    });

    test('keeps optional fields null when they are not set', () {
      const bare = ProductSnapshot(productId: ProductId('x'), name: 'X');
      final json = bare.toJson();

      expect(json['barcode'], isNull);
      expect(json['category'], isNull);
      expect(json['unit'], isNull);
      expect(ProductSnapshot.fromJson(json), bare);
    });
  });

  group('stock command', () {
    for (final MapEntry(key: type, value: command) in commands.entries) {
      test('$type carries its type and round-trips through JSON', () {
        final json = command.toJson();

        expect(command.type, type);
        expect(json['type'], type);
        expect(json['operationId'], 'op-1');
        expect(json['ownerId'], 'owner-1');
        expect(json['occurredAt'], '2026-12-09T10:15:00.000Z');
        expect(json['lines'], [line.toJson()]);

        final restored = StockCommand.fromJson(json);

        expect(restored, command);
        expect(restored.runtimeType, command.runtimeType);
      });
    }

    test('JSON restores each concrete command type', () {
      final restored = [
        for (final command in commands.values)
          StockCommand.fromJson(command.toJson()),
      ];

      expect(restored[0], isA<AddStockCommand>());
      expect(restored[1], isA<ConsumeStockCommand>());
      expect(restored[2], isA<DiscardStockCommand>());
    });

    test('an unknown command type is rejected', () {
      final json = {...commands['add']!.toJson(), 'type': 'unknown'};

      expect(() => StockCommand.fromJson(json), throwsFormatException);
    });

    test('commands differ when their lines differ', () {
      final more = AddStockCommand(
        operationId: operation,
        ownerId: owner,
        lines: const [line, line],
        occurredAt: at,
      );

      expect(more, isNot(commands['add']));
      expect(more.toJson()['lines'], hasLength(2));
    });
  });
}
