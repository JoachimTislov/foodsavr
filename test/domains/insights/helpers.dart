import 'package:clock/clock.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/purchase_observed.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/history/api.dart';
import 'package:foodsavr/domains/history/testing.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/insights/src/history_insights_api.dart';

/// The pinned "now" every insights test runs at.
final now = DateTime.utc(2026, 12, 10, 12);

const ownerA = OwnerId('owner-a');
const ownerB = OwnerId('owner-b');

const milk = ProductSnapshot(productId: ProductId('p-milk'), name: 'Milk');
const bread = ProductSnapshot(productId: ProductId('p-bread'), name: 'Bread');
const coffee = ProductSnapshot(
  productId: ProductId('p-coffee'),
  name: 'Coffee',
);
const yogurt = ProductSnapshot(
  productId: ProductId('p-yogurt'),
  name: 'Yogurt',
);
const eggs = ProductSnapshot(productId: ProductId('p-eggs'), name: 'Eggs');

StockLine line(ProductSnapshot product, double quantity) =>
    StockLine(product: product, quantity: quantity);

PurchasedItem purchasedItem(
  ProductSnapshot product,
  double quantity,
  double? unitPrice,
  String? currency,
) => PurchasedItem(
  product: product,
  quantity: quantity,
  unitPrice: unitPrice,
  currency: currency,
);

StockAdded stockAdded(
  String eventId,
  OwnerId ownerId,
  DateTime at,
  List<StockLine> lines,
) => StockAdded(
  eventId: eventId,
  ownerId: ownerId,
  occurredAt: at,
  operationId: OperationId(eventId),
  lines: lines,
);

StockConsumed stockConsumed(
  String eventId,
  OwnerId ownerId,
  DateTime at,
  List<StockLine> lines,
) => StockConsumed(
  eventId: eventId,
  ownerId: ownerId,
  occurredAt: at,
  operationId: OperationId(eventId),
  lines: lines,
);

StockDiscarded stockDiscarded(
  String eventId,
  OwnerId ownerId,
  DateTime at,
  List<StockLine> lines,
) => StockDiscarded(
  eventId: eventId,
  ownerId: ownerId,
  occurredAt: at,
  operationId: OperationId(eventId),
  lines: lines,
);

StockEffectReverted stockEffectReverted(
  String eventId,
  OwnerId ownerId,
  DateTime at, {
  int shortfall = 0,
  StockEffectKind effect = StockEffectKind.add,
  String? operationId,
}) => StockEffectReverted(
  eventId: eventId,
  ownerId: ownerId,
  occurredAt: at,
  operationId: OperationId(operationId ?? eventId),
  effect: effect,
  shortfall: shortfall,
);

ItemBought itemBought(
  String eventId,
  OwnerId ownerId,
  DateTime at,
  ProductSnapshot product,
  double quantity,
) => ItemBought(
  eventId: eventId,
  ownerId: ownerId,
  occurredAt: at,
  listEntryId: ListEntryId(eventId),
  line: line(product, quantity),
);

ItemBuyRejected itemBuyRejected(
  String eventId,
  OwnerId ownerId,
  DateTime at,
  ProductSnapshot product,
  double quantity,
) => ItemBuyRejected(
  eventId: eventId,
  ownerId: ownerId,
  occurredAt: at,
  listEntryId: ListEntryId(eventId),
  line: line(product, quantity),
);

PurchaseRecorded purchaseRecorded(
  String eventId,
  OwnerId ownerId,
  DateTime at, {
  required List<PurchasedItem> items,
  String? store,
}) => PurchaseRecorded(
  eventId: eventId,
  ownerId: ownerId,
  occurredAt: at,
  observation: PurchaseObserved(
    observationId: eventId,
    ownerId: ownerId,
    occurredAt: at,
    items: items,
    store: store,
  ),
);

/// A [HistoryApi] that records every query it was asked, so a test can pin
/// the exact query contract the adapter relies on.
class CountingHistoryApi implements HistoryApi {
  CountingHistoryApi(this._inner);

  final HistoryApi _inner;

  /// Every query seen, in call order.
  final List<HistoryQuery> queries = [];

  @override
  Future<void> record(DomainEvent event) => _inner.record(event);

  @override
  Future<List<DomainEvent>> query(HistoryQuery query) async {
    queries.add(query);
    return _inner.query(query);
  }

  @override
  Future<bool> isPurchaseCaptureEnabled(OwnerId ownerId) =>
      _inner.isPurchaseCaptureEnabled(ownerId);

  @override
  Future<void> setPurchaseCaptureEnabled(OwnerId ownerId, bool enabled) =>
      _inner.setPurchaseCaptureEnabled(ownerId, enabled);
}

/// A wired-up [HistoryInsightsApi] over in-memory fakes, pinned to [now].
class InsightsHarness {
  InsightsHarness() {
    rawHistory = FakeHistoryApi();
    history = CountingHistoryApi(rawHistory);
    inventory = FakeInventoryApi();
    api = HistoryInsightsApi(history, inventory, clock: Clock.fixed(now));
    // Observed purchases are recorded only while capture is on (D4).
    rawHistory.purchaseCapture[ownerA.value] = true;
    rawHistory.purchaseCapture[ownerB.value] = true;
  }

  late final FakeHistoryApi rawHistory;
  late final CountingHistoryApi history;
  late final FakeInventoryApi inventory;
  late final HistoryInsightsApi api;
}
