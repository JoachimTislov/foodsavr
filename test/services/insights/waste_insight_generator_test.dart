import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/insights/api.dart';
import 'package:foodsavr/domains/insights/testing.dart';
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

/// An [InsightsApi] whose every read fails, as when the store is offline.
class _FailingInsightsApi implements InsightsApi {
  @override
  Future<List<ActivityFeedEntry>> getActivityFeed(
    OwnerId ownerId, {
    DateTime? since,
    DateTime? until,
    Set<ActivityKind>? kinds,
    int? limit,
  }) async => throw StateError('offline');

  @override
  Future<ExpiringSnapshot> getExpiringSnapshot(
    OwnerId ownerId, {
    int windowDays = 7,
  }) => throw StateError('offline');

  @override
  Future<WasteProjection> getWasteProjection(
    OwnerId ownerId, {
    required DateTime since,
    DateTime? until,
  }) => throw StateError('offline');

  @override
  Future<SpendProjection> getSpendProjection(
    OwnerId ownerId, {
    required DateTime since,
    DateTime? until,
  }) => throw StateError('offline');
}

final _now = DateTime(2026, 12, 3, 12);

const _milk = ProductSnapshot(
  productId: ProductId('p-milk'),
  name: 'Milk',
  category: 'dairy',
);
const _bread = ProductSnapshot(
  productId: ProductId('p-bread'),
  name: 'Bread',
  category: 'bakery',
);

ActivityFeedEntry _entry(
  String eventId,
  ActivityKind kind, {
  Duration age = const Duration(days: 1),
  int quantity = 1,
  ProductSnapshot product = _milk,
  StockEffectKind effect = StockEffectKind.add,
  String? operationId,
  int shortfall = 0,
}) => ActivityFeedEntry(
  eventId: eventId,
  ownerId: const OwnerId('user'),
  occurredAt: _now.subtract(age),
  kind: kind,
  summaryName: product.name,
  quantity: quantity,
  shortfall: kind == ActivityKind.reverted ? shortfall : null,
  sourceEvent: switch (kind) {
    ActivityKind.consumed => StockConsumed(
      eventId: eventId,
      ownerId: const OwnerId('user'),
      occurredAt: _now.subtract(age),
      operationId: OperationId(operationId ?? eventId),
      lines: [StockLine(product: product, quantity: quantity.toDouble())],
    ),
    ActivityKind.discarded => StockDiscarded(
      eventId: eventId,
      ownerId: const OwnerId('user'),
      occurredAt: _now.subtract(age),
      operationId: OperationId(operationId ?? eventId),
      lines: [StockLine(product: product, quantity: quantity.toDouble())],
    ),
    ActivityKind.added => StockAdded(
      eventId: eventId,
      ownerId: const OwnerId('user'),
      occurredAt: _now.subtract(age),
      operationId: OperationId(operationId ?? eventId),
      lines: [StockLine(product: product, quantity: quantity.toDouble())],
    ),
    _ => StockEffectReverted(
      eventId: eventId,
      ownerId: const OwnerId('user'),
      occurredAt: _now.subtract(age),
      operationId: OperationId(operationId ?? eventId),
      effect: effect,
      shortfall: shortfall,
    ),
  },
);

InventoryCommand _legacyEvent(
  String id,
  InventoryCommandType type, {
  Duration age = const Duration(days: 1),
  int quantity = 1,
}) => InventoryCommand(
  externalId: id,
  type: type,
  productId: 'p',
  quantity: quantity,
  occurredAt: _now.subtract(age),
);

void main() {
  test('reads the current period and categories from the domain', () async {
    final api = FakeInsightsApi()
      ..feedByOwner['user'] = [
        _entry('new', ActivityKind.consumed, age: const Duration(days: 3)),
        _entry(
          'older',
          ActivityKind.consumed,
          age: const Duration(days: 10),
          quantity: 2,
        ),
        _entry(
          'previous',
          ActivityKind.consumed,
          age: const Duration(days: 40),
          quantity: 4,
          product: _bread,
        ),
      ]
      ..wasteByOwner['user'] = WasteProjection(
        since: _now.subtract(const Duration(days: 30)),
        until: _now,
        consumedUnits: 5,
        discardedUnits: 3,
        revertedShortfallUnits: 0,
        wasteRatio: 3 / 8,
        topDiscardedProducts: [
          ProductWasteCount(
            product: _milk,
            discardedUnits: 3,
            consumedUnits: 5,
          ),
          ProductWasteCount(
            product: _bread,
            discardedUnits: 2,
            consumedUnits: 0,
          ),
        ],
      );
    final events = _Events([
      _legacyEvent('legacy', InventoryCommandType.discarded),
    ]);
    final generator = WasteInsightGenerator(events, api)..clock = () => _now;

    final insight = await generator.generate('user');

    // The domain answered, so the inbox was never read.
    expect(events.requestedSince, isNull);
    expect(insight.current.used, 5);
    expect(insight.current.discarded, 3);
    expect(insight.previous.used, 4);
    expect(insight.topDiscarded, [
      (category: 'dairy', quantity: 3),
      (category: 'bakery', quantity: 2),
    ]);
    expect(insight.weeks, hasLength(WasteInsightGenerator.weekCount));
    expect(insight.weeks.last.totals.used, 1);
    expect(insight.weeks[insight.weeks.length - 2].totals.used, 2);
    expect(insight.isEmpty, isFalse);
  });

  test('falls back to the inbox when the domain history is empty', () async {
    final api = FakeInsightsApi();
    final events = _Events([
      _legacyEvent('a', InventoryCommandType.consumed, quantity: 3),
    ]);
    final generator = WasteInsightGenerator(events, api)..clock = () => _now;

    final insight = await generator.generate('user');

    expect(events.requestedSince, _now.subtract(const Duration(days: 60)));
    expect(insight.current.used, 3);
  });

  test('falls back to the inbox when the domain read fails', () async {
    final events = _Events([
      _legacyEvent('a', InventoryCommandType.consumed, quantity: 2),
    ]);
    final generator = WasteInsightGenerator(events, _FailingInsightsApi())
      ..clock = () => _now;

    final insight = await generator.generate('user');

    expect(insight.current.used, 2);
    expect(events.requestedSince, _now.subtract(const Duration(days: 60)));
  });

  test(
    'falls back to the inbox when domain history only has add/revert events',
    () async {
      final api = _FilteringFakeInsightsApi()
        ..feedByOwner['user'] = [
          _entry('added-1', ActivityKind.added, age: const Duration(days: 1)),
          _entry(
            'reverted-1',
            ActivityKind.reverted,
            age: const Duration(days: 1),
          ),
        ];
      final events = _Events([
        _legacyEvent('a', InventoryCommandType.consumed, quantity: 4),
      ]);
      final generator = WasteInsightGenerator(events, api)..clock = () => _now;

      final insight = await generator.generate('user');

      expect(api.feedCalls.first.$4, const {
        ActivityKind.consumed,
        ActivityKind.discarded,
      });
      expect(events.requestedSince, _now.subtract(const Duration(days: 60)));
      expect(insight.current.used, 4);
    },
  );

  test(
    'excludes reverted consume and discard units from weeks and previous period',
    () async {
      final api = _FilteringFakeInsightsApi()
        ..feedByOwner['user'] = [
          // Fully reverted consume in newest week.
          _entry(
            'c-full',
            ActivityKind.consumed,
            age: const Duration(days: 2),
            quantity: 4,
          ),
          _entry(
            'r-c-full',
            ActivityKind.reverted,
            age: const Duration(days: 1),
            quantity: 0,
            effect: StockEffectKind.consume,
            operationId: 'c-full',
          ),
          // Partially reverted discard in newest week: shortfall 2 remains.
          _entry(
            'd-partial',
            ActivityKind.discarded,
            age: const Duration(days: 3),
            quantity: 5,
            product: _bread,
          ),
          _entry(
            'r-d-partial',
            ActivityKind.reverted,
            age: const Duration(days: 2),
            quantity: 0,
            effect: StockEffectKind.discard,
            operationId: 'd-partial',
            shortfall: 2,
          ),
          // Unrelated and mismatched reverts leave this consume untouched.
          _entry(
            'c-keep',
            ActivityKind.consumed,
            age: const Duration(days: 4),
            quantity: 3,
          ),
          _entry(
            'r-unrelated',
            ActivityKind.reverted,
            age: const Duration(days: 1),
            quantity: 0,
            effect: StockEffectKind.consume,
            operationId: 'other-op',
          ),
          _entry(
            'r-wrong-effect',
            ActivityKind.reverted,
            age: const Duration(days: 1),
            quantity: 0,
            effect: StockEffectKind.discard,
            operationId: 'c-keep',
          ),
          // Previous period: fully reverted discard and partially reverted consume.
          _entry(
            'prev-d-full',
            ActivityKind.discarded,
            age: const Duration(days: 40),
            quantity: 6,
            product: _bread,
          ),
          _entry(
            'r-prev-d-full',
            ActivityKind.reverted,
            age: const Duration(days: 39),
            quantity: 0,
            effect: StockEffectKind.discard,
            operationId: 'prev-d-full',
          ),
          _entry(
            'prev-c-partial',
            ActivityKind.consumed,
            age: const Duration(days: 42),
            quantity: 7,
          ),
          _entry(
            'r-prev-c-partial',
            ActivityKind.reverted,
            age: const Duration(days: 41),
            quantity: 0,
            effect: StockEffectKind.consume,
            operationId: 'prev-c-partial',
            shortfall: 2,
          ),
        ];
      final events = _Events(const []);
      final generator = WasteInsightGenerator(events, api)..clock = () => _now;

      final insight = await generator.generate('user');

      expect(api.feedCalls[1].$4, const {
        ActivityKind.consumed,
        ActivityKind.discarded,
        ActivityKind.reverted,
      });
      expect(insight.weeks.last.totals.used, 3);
      expect(insight.weeks.last.totals.discarded, 2);
      expect(insight.previous.used, 2);
      expect(insight.previous.discarded, 0);
    },
  );
}

class _FilteringFakeInsightsApi extends FakeInsightsApi {
  @override
  Future<List<ActivityFeedEntry>> getActivityFeed(
    OwnerId ownerId, {
    DateTime? since,
    DateTime? until,
    Set<ActivityKind>? kinds,
    int? limit,
  }) async {
    feedCalls.add((ownerId, since, until, kinds, limit));
    final entries = (feedByOwner[ownerId.value] ?? const []).where((entry) {
      if (kinds != null && !kinds.contains(entry.kind)) return false;
      if (since != null && entry.occurredAt.isBefore(since)) return false;
      if (until != null && entry.occurredAt.isAfter(until)) return false;
      return true;
    }).toList();
    return entries.take(limit ?? entries.length).toList();
  }
}
