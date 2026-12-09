import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

final _at = DateTime.utc(2026, 12, 9, 10, 15);
final _owner = OwnerId('owner-1');
final _milk = ProductSnapshot(
  productId: ProductId('milk'),
  name: 'Milk',
  barcode: '7012345678901',
  category: 'dairy',
  unit: 'pcs',
);
final _line = StockLine(product: _milk, quantity: 2);

/// One event per concrete type, keyed by its golden file name.
final _events = <String, DomainEvent>{
  'stock_added': StockAdded(
    eventId: 'evt-1',
    ownerId: _owner,
    occurredAt: _at,
    operationId: OperationId('op-1'),
    lines: [
      _line,
      StockLine(product: _milk, quantity: 0.5),
    ],
  ),
  'stock_consumed': StockConsumed(
    eventId: 'evt-2',
    ownerId: _owner,
    occurredAt: _at,
    operationId: OperationId('op-2'),
    lines: [_line],
  ),
  'stock_discarded': StockDiscarded(
    eventId: 'evt-3',
    ownerId: _owner,
    occurredAt: _at,
    operationId: OperationId('op-3'),
    lines: [_line],
  ),
  'stock_effect_reverted': StockEffectReverted(
    eventId: 'evt-4',
    ownerId: _owner,
    occurredAt: _at,
    operationId: OperationId('op-1'),
    effect: StockEffectKind.add,
    shortfall: 2,
  ),
  'item_bought': ItemBought(
    eventId: 'evt-5',
    ownerId: _owner,
    occurredAt: _at,
    listEntryId: ListEntryId('list-entry-1'),
    line: _line,
  ),
  'item_buy_rejected': ItemBuyRejected(
    eventId: 'evt-6',
    ownerId: _owner,
    occurredAt: _at,
    listEntryId: ListEntryId('list-entry-1'),
    line: _line,
  ),
  'purchase_recorded': PurchaseRecorded(
    eventId: 'evt-7',
    ownerId: _owner,
    occurredAt: _at,
    observation: PurchaseObserved(
      observationId: 'obs-1',
      ownerId: _owner,
      occurredAt: _at,
      store: 'store-1',
      items: [
        PurchasedItem(
          product: _milk,
          quantity: 2,
          unitPrice: 24.9,
          currency: 'NOK',
        ),
      ],
    ),
  ),
};

Map<String, dynamic> _golden(String name) =>
    jsonDecode(File('test/contracts/goldens/$name.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  group('domain events', () {
    test('every concrete event type has a golden file', () {
      final goldens = Directory('test/contracts/goldens')
          .listSync()
          .map((file) => file.uri.pathSegments.last.replaceAll('.json', ''))
          .toSet();

      expect(goldens, _events.keys.toSet());
    });

    for (final MapEntry(key: name, value: event) in _events.entries) {
      test('$name keeps its JSON golden', () {
        expect(jsonEncode(event.toJson()), jsonEncode(_golden(name)));
      });

      test('$name round-trips through JSON', () {
        final restored = DomainEvent.fromJson(event.toJson());

        expect(restored, event);
        expect(restored.runtimeType, event.runtimeType);
        expect(restored.toJson(), event.toJson());
      });
    }

    test('JSON restores the concrete event types', () {
      final restored = [
        for (final event in _events.values)
          DomainEvent.fromJson(event.toJson()),
      ];

      expect(restored.map((event) => event.type), [
        'stock.added',
        'stock.consumed',
        'stock.discarded',
        'stock.effectReverted',
        'list.itemBought',
        'list.itemBuyRejected',
        'purchase.recorded',
      ]);
      expect(restored[0], isA<StockAdded>());
      expect(restored[3], isA<StockEffectReverted>());
    });

    test('a local time equals its serialized UTC form', () {
      final local = StockConsumed(
        eventId: 'evt-2',
        ownerId: _owner,
        occurredAt: DateTime(2026, 12, 9, 10, 15),
        operationId: OperationId('op-2'),
        lines: [_line],
      );

      expect(DomainEvent.fromJson(local.toJson()), local);
    });

    test('every event carries the schema version and its base fields', () {
      for (final event in _events.values) {
        final json = event.toJson();

        expect(json['schemaVersion'], DomainEvent.schemaVersion);
        expect(json, containsPair('eventId', event.eventId));
        expect(json['ownerId'], 'owner-1');
        expect(json['occurredAt'], '2026-12-09T10:15:00.000Z');
      }
    });

    test('an unknown event type is rejected', () {
      final json = {
        ..._events['stock_consumed']!.toJson(),
        'type': 'stock.unknown',
      };

      expect(() => DomainEvent.fromJson(json), throwsA(isA<FormatException>()));
    });

    test('an unsupported schema version is rejected', () {
      final json = {
        ..._events['stock_consumed']!.toJson(),
        'schemaVersion': DomainEvent.schemaVersion + 1,
      };

      expect(() => DomainEvent.fromJson(json), throwsA(isA<FormatException>()));
    });

    test('events with different IDs are not equal', () {
      final first = _events['stock_consumed']!;
      final second = StockConsumed(
        eventId: 'evt-other',
        ownerId: _owner,
        occurredAt: _at,
        operationId: OperationId('op-2'),
        lines: [_line],
      );

      expect(first, isNot(second));
      expect({first, second}, hasLength(2));
    });
  });
}
