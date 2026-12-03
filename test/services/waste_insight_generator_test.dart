import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/interfaces/i_inventory_event_repository.dart';
import 'package:foodsavr/models/inventory_command.dart';
import 'package:foodsavr/services/insights/waste_insight_generator.dart';

class _Events implements IInventoryEventRepository {
  final List<InventoryCommand> commands;
  DateTime? requestedSince;

  _Events(this.commands);

  @override
  Future<List<InventoryCommand>> listSince(
    String userId,
    DateTime since,
  ) async {
    requestedSince = since;
    return [
      for (final command in commands)
        if (!command.occurredAt.isBefore(since)) command,
    ];
  }
}

final _now = DateTime(2026, 12, 3, 12);

InventoryCommand _event(
  String id,
  InventoryCommandType type, {
  Duration age = const Duration(days: 1),
  int quantity = 1,
  String? category,
  String? dismisses,
}) => InventoryCommand(
  externalId: id,
  type: type,
  productId: 'p',
  quantity: quantity,
  occurredAt: _now.subtract(age),
  category: category,
  dismissesEventId: dismisses,
);

const _used = InventoryCommandType.consumed;
const _thrown = InventoryCommandType.discarded;

void main() {
  Future<WasteInsightGenerator> generator(
    List<InventoryCommand> events,
  ) async => WasteInsightGenerator(_Events(events))..clock = () => _now;

  test('no data gives an empty insight', () async {
    final insight = await (await generator([])).generate('user');

    expect(insight.isEmpty, isTrue);
    expect(insight.current.wasteRatio, isNull);
    expect(insight.trendPoints, isNull);
    expect(insight.topDiscarded, isEmpty);
    expect(insight.weeks, hasLength(WasteInsightGenerator.weekCount));
  });

  test('everything used gives a zero waste ratio', () async {
    final insight = await (await generator([
      _event('a', _used, quantity: 3),
      _event('b', _used, quantity: 2),
    ])).generate('user');

    expect(insight.current.used, 5);
    expect(insight.current.discarded, 0);
    expect(insight.current.wasteRatio, 0);
    expect(insight.topDiscarded, isEmpty);
  });

  test('mixed actions give ratio, trend and top categories', () async {
    const earlier = Duration(days: 40);
    final insight = await (await generator([
      _event('a', _used, quantity: 6),
      _event('b', _thrown, quantity: 2, category: 'Dairy'),
      _event('c', _thrown, category: 'dairy'),
      _event('d', _thrown, quantity: 2, category: 'bakery'),
      _event('e', _thrown, category: 'fruits'),
      _event('f', _thrown),
      _event('g', _used, age: earlier),
      _event('h', _thrown, age: earlier),
      // Undone: neither it nor its compensation counts.
      _event('i', _thrown, quantity: 9),
      _event(
        'j',
        InventoryCommandType.dismissed,
        quantity: 9,
        dismisses: 'userCommand:app:i',
      ),
    ])).generate('user');

    expect(insight.current.used, 6);
    expect(insight.current.discarded, 7);
    expect(insight.previous.wasteRatio, 0.5);
    expect(insight.trendPoints, 4);
    expect(insight.topDiscarded, [
      (category: 'dairy', quantity: 3),
      (category: 'bakery', quantity: 2),
      (category: null, quantity: 1),
    ]);
  });

  test('period and week boundaries follow the injected clock', () async {
    const tick = Duration(seconds: 1);
    const period = Duration(days: 30);
    final events = _Events([
      _event('inside', _used, age: period - tick),
      _event('edge', _thrown, age: period),
      _event('oldest', _thrown, age: period * 2 - tick, quantity: 2),
      _event('outside', _thrown, age: period * 2, quantity: 5),
      _event('week', _used, age: const Duration(days: 7), quantity: 4),
      _event('skewed', _used, age: -tick),
    ]);
    final insight = await (WasteInsightGenerator(
      events,
    )..clock = () => _now).generate('user');

    expect(events.requestedSince, _now.subtract(period * 2));
    expect(insight.current.used, 6);
    expect(insight.current.discarded, 0);
    expect(insight.previous.discarded, 3);
    expect(insight.weeks.last.totals.used, 1);
    expect(insight.weeks[insight.weeks.length - 2].totals.used, 4);
    expect(insight.weeks.last.start, _now.subtract(const Duration(days: 7)));
  });
}
