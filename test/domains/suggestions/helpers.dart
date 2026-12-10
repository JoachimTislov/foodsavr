import 'package:clock/clock.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/catalogue/testing.dart';
import 'package:foodsavr/domains/history/api.dart';
import 'package:foodsavr/domains/history/testing.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/suggestions/src/derived_suggestions_api.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

/// The pinned "now" every suggestions test runs at.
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

const milkId = ProductId('p-milk');
const breadId = ProductId('p-bread');

StockLine line(ProductSnapshot product, double quantity) =>
    StockLine(product: product, quantity: quantity);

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

/// A [HistoryApi] that records every query it was asked, so a test can tell
/// a cache hit from a rebuild and pin the exact query contract.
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

/// A wired-up [DerivedSuggestionsApi] over in-memory fakes, pinned to [now].
class SuggestionsHarness {
  SuggestionsHarness() {
    rawHistory = FakeHistoryApi();
    history = CountingHistoryApi(rawHistory);
    inventory = FakeInventoryApi();
    catalogue = FakeCatalogueApi();
    store = InMemoryLocalKeyValueStore();
    api = DerivedSuggestionsApi(
      history,
      inventory,
      catalogue,
      store,
      clock: Clock.fixed(now),
    );
  }

  late final FakeHistoryApi rawHistory;
  late final CountingHistoryApi history;
  late final FakeInventoryApi inventory;
  late final FakeCatalogueApi catalogue;
  late final LocalKeyValueStore store;
  late final DerivedSuggestionsApi api;

  /// Adds one personal catalogue entry for [ownerId] under [id].
  void addCatalogueEntry(
    String ownerId,
    String id,
    String name, {
    String? category,
    String? unit,
  }) {
    catalogue.personal.putIfAbsent(ownerId, () => {})[id] = CatalogueEntry(
      id: id,
      ownerId: OwnerId(ownerId),
      name: name,
      category: category,
      unit: unit,
    );
  }
}
