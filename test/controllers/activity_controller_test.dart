import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/domain_lifecycle.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_command.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/contracts/stock_outcome.dart';
import 'package:foodsavr/controllers/activity_controller.dart';
import 'package:foodsavr/domains/insights/api.dart';
import 'package:foodsavr/domains/insights/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/interfaces/i_activity_repository.dart';
import 'package:foodsavr/models/inbox_event.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:mocktail/mocktail.dart';

class _MockProducts extends Mock implements ProductService {}

class _Activity implements IActivityRepository {
  _Activity(this.pages);

  final List<List<InboxEvent>> pages;

  @override
  Future<InboxPage> page(
    String userId, {
    Object? cursor,
    int limit = 30,
  }) async {
    final index = cursor as int? ?? 0;
    return (
      events: pages[index],
      next: index + 1 < pages.length ? index + 1 : null,
    );
  }
}

/// An [InventoryApi] that records every revert, or rejects writes as paused.
class _Inventory implements InventoryApi {
  final reverted = <(OwnerId, OperationId)>[];

  /// When set, every revert is rejected with it.
  DomainPausedException? rejection;

  @override
  Future<StockOutcome> applyStock(StockCommand command) async =>
      throw UnimplementedError();

  @override
  Future<RevertOutcome> revertEffect(
    OwnerId ownerId,
    OperationId operationId,
  ) async {
    final rejection = this.rejection;
    if (rejection != null) throw rejection;
    reverted.add((ownerId, operationId));
    return RevertOutcome(
      operationId: operationId,
      ownerId: ownerId,
      reverted: true,
    );
  }

  /// A double that owns no legacy data, so it migrates nothing.
  @override
  Future<int> migrateLegacyOwner(OwnerId ownerId) async => 0;
}

const _owner = OwnerId('user');
const _milk = ProductSnapshot(productId: ProductId('p-milk'), name: 'Milk');

final _at = DateTime(2026, 3, 2, 12);

ActivityFeedEntry _domainEntry(
  String eventId, {
  ActivityKind kind = ActivityKind.consumed,
  DateTime? at,
  int quantity = 1,
}) => ActivityFeedEntry(
  eventId: eventId,
  ownerId: _owner,
  occurredAt: at ?? _at,
  kind: kind,
  summaryName: _milk.name,
  quantity: quantity,
  sourceEvent: switch (kind) {
    ActivityKind.added => StockAdded(
      eventId: eventId,
      ownerId: _owner,
      occurredAt: at ?? _at,
      operationId: OperationId(eventId),
      lines: [StockLine(product: _milk, quantity: quantity.toDouble())],
    ),
    ActivityKind.consumed => StockConsumed(
      eventId: eventId,
      ownerId: _owner,
      occurredAt: at ?? _at,
      operationId: OperationId(eventId),
      lines: [StockLine(product: _milk, quantity: quantity.toDouble())],
    ),
    ActivityKind.discarded => StockDiscarded(
      eventId: eventId,
      ownerId: _owner,
      occurredAt: at ?? _at,
      operationId: OperationId(eventId),
      lines: [StockLine(product: _milk, quantity: quantity.toDouble())],
    ),
    _ => StockEffectReverted(
      eventId: eventId,
      ownerId: _owner,
      occurredAt: at ?? _at,
      operationId: OperationId(eventId),
      effect: StockEffectKind.add,
      shortfall: 0,
    ),
  },
);

ActivityFeedEntry _revertedMarker(String operationId, DateTime at) =>
    ActivityFeedEntry(
      eventId: 'marker-$operationId',
      ownerId: _owner,
      occurredAt: at,
      kind: ActivityKind.reverted,
      quantity: 0,
      sourceEvent: StockEffectReverted(
        eventId: 'marker-$operationId',
        ownerId: _owner,
        occurredAt: at,
        operationId: OperationId(operationId),
        effect: StockEffectKind.consume,
        shortfall: 0,
      ),
    );

InboxEvent _command(String externalId) => InboxEvent(
  id: 'userCommand:app:$externalId',
  source: 'userCommand',
  receivedAt: _at,
  occurredAt: _at,
  payload: const {
    'type': 'consumed',
    'productId': 'p-milk',
    'quantity': 1,
    'productName': 'Milk',
  },
);

FakeInsightsApi _api(List<ActivityFeedEntry> feed) =>
    FakeInsightsApi()..feedByOwner['user'] = feed;

ActivityController _controller(
  InsightsApi? api,
  _Inventory? inventory, {
  List<List<InboxEvent>> pages = const [[]],
}) => ActivityController(
  _Activity(pages),
  _MockProducts(),
  'user',
  insightsApi: api,
  inventoryApi: inventory,
);

void main() {
  test('merges the domain feed with the inbox, newest first', () async {
    final older = DateTime(2026, 3, 1, 12);
    final controller = _controller(
      _api([
        _domainEntry('domain-new', at: _at),
        _domainEntry('domain-old', at: older),
      ]),
      null,
      pages: [
        [_command('legacy')],
      ],
    );

    await controller.refresh();

    final rows = controller.rows;
    expect(rows, hasLength(3));
    // The same instant keeps the inbox entry first.
    expect(rows[0].key, 'userCommand:app:legacy');
    expect(rows[1].key, 'domain-new');
    expect(rows[2].key, 'domain-old');
  });

  test('drops a domain event the inbox already lists', () async {
    final controller = _controller(
      _api([_domainEntry('userCommand:app:legacy')]),
      null,
      pages: [
        [_command('legacy')],
      ],
    );

    await controller.refresh();

    expect(controller.rows.map((row) => row.key), ['userCommand:app:legacy']);
  });

  test(
    'lists only displayable domain kinds and marks reverted effects',
    () async {
      final controller = _controller(
        _api([
          _domainEntry('consumed'),
          _revertedMarker('consumed', _at),
          _domainEntry('bought', kind: ActivityKind.bought),
        ]),
        null,
      );

      await controller.refresh();

      final rows = controller.rows.whereType<DomainActivityRow>().toList();
      expect(rows, hasLength(1));
      expect(rows.single.entry.eventId, 'consumed');
      // The marker names the operation its revert undid, so the row shows as
      // already reverted and offers no second revert.
      expect(rows.single.reverted, isTrue);
      expect(rows.single.canRevert, isFalse);
    },
  );

  test('reverts a domain entry once through the inventory domain', () async {
    final inventory = _Inventory();
    final controller = _controller(_api([_domainEntry('op-1')]), inventory);

    await controller.refresh();
    final row = controller.rows.single as DomainActivityRow;
    expect(row.canRevert, isTrue);

    await controller.revertDomain(row.entry);
    await controller.revertDomain(row.entry);

    expect(inventory.reverted, [(_owner, OperationId('op-1'))]);
    expect((controller.rows.single as DomainActivityRow).reverted, isTrue);
  });

  test('propagates a paused inventory domain and stays revertible', () async {
    final inventory = _Inventory()
      ..rejection = const DomainPausedException(
        domainId: 'inventory',
        mode: DomainMode.paused,
      );
    final controller = _controller(_api([_domainEntry('op-1')]), inventory);

    await controller.refresh();
    final row = controller.rows.single as DomainActivityRow;

    await expectLater(
      controller.revertDomain(row.entry),
      throwsA(isA<DomainPausedException>()),
    );

    expect(controller.reverting, isNull);
    expect((controller.rows.single as DomainActivityRow).reverted, isFalse);
    expect(inventory.reverted, isEmpty);
  });

  test('without a domain feed the rows stay legacy-only', () async {
    final controller = _controller(
      null,
      null,
      pages: [
        [_command('legacy')],
      ],
    );

    await controller.refresh();

    expect(controller.rows.map((row) => row.key), ['userCommand:app:legacy']);
    expect(controller.rows.single, isA<LegacyActivityRow>());
  });

  test(
    'a stale overlapping refresh does not overwrite newer revert state',
    () async {
      final firstFeed = Completer<List<ActivityFeedEntry>>();
      final secondFeed = Completer<List<ActivityFeedEntry>>();
      var calls = 0;
      final insights = _ControlledInsightsApi(() {
        calls++;
        return calls == 1 ? firstFeed.future : secondFeed.future;
      });
      final controller = _controller(insights, _Inventory());

      final staleRefresh = controller.refresh();
      final newerRefresh = controller.refresh();

      // Newer refresh resolves first with op-1 already reverted.
      secondFeed.complete([_domainEntry('op-1'), _revertedMarker('op-1', _at)]);
      await newerRefresh;
      expect((controller.rows.single as DomainActivityRow).reverted, isTrue);

      // Stale refresh resolves afterwards without the revert marker.
      firstFeed.complete([_domainEntry('op-1')]);
      await staleRefresh;

      final row = controller.rows.single as DomainActivityRow;
      expect(row.reverted, isTrue);
      expect(row.canRevert, isFalse);
    },
  );
}

class _ControlledInsightsApi implements InsightsApi {
  _ControlledInsightsApi(this._onFeed);

  final Future<List<ActivityFeedEntry>> Function() _onFeed;

  @override
  Future<List<ActivityFeedEntry>> getActivityFeed(
    OwnerId ownerId, {
    DateTime? since,
    DateTime? until,
    Set<ActivityKind>? kinds,
    int? limit,
  }) => _onFeed();

  @override
  Future<ExpiringSnapshot> getExpiringSnapshot(
    OwnerId ownerId, {
    int windowDays = 7,
  }) => throw UnimplementedError();

  @override
  Future<WasteProjection> getWasteProjection(
    OwnerId ownerId, {
    required DateTime since,
    DateTime? until,
  }) => throw UnimplementedError();

  @override
  Future<SpendProjection> getSpendProjection(
    OwnerId ownerId, {
    required DateTime since,
    DateTime? until,
  }) => throw UnimplementedError();
}
