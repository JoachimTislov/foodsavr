import 'package:clock/clock.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/insights/api.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/suggestions/api.dart';
import 'package:foodsavr/models/activity_entry.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/dashboard_insights.dart';
import 'package:foodsavr/models/inbox_event.dart';
import 'package:foodsavr/models/inventory_command.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/models/registration_draft.dart';
import 'package:foodsavr/models/shopping_text_item.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/models/waste_insight.dart';
import 'package:foodsavr/utils/collection_types.dart';

/// Pure in-memory Norwegian grocery fixtures mirroring `design/src/fixtures/kitchen.mjs`
/// with zero Firebase or GetIt runtime side effects.
abstract final class KitchenFixtures {
  static const userId = 'widgetbook-user';
  static const userOwner = OwnerId(userId);
  static const globalOwner = OwnerId('global');

  /// Reference date documented in `design/src/fixtures/kitchen.mjs` (Mon 30 Nov 2026).
  static final designAnchorDate = DateTime(2026, 11, 30);

  static DateTime _dayOffset(int days, [DateTime? now]) {
    final anchor = now ?? clock.now();
    return DateTime(anchor.year, anchor.month, anchor.day + days);
  }

  static final milkProduct = const Product(
    id: 'prod-milk',
    name: 'TINE Lettmelk 1 l',
    description: '1 l · Fridge',
    userId: userId,
    category: 'dairy',
    barcode: '7038010000843',
    registryType: 'personal',
    tags: ['fridge', 'dairy'],
  );

  static final minceProduct = const Product(
    id: 'prod-mince',
    name: 'Kjøttdeig 400 g',
    description: '400 g · Fridge',
    userId: userId,
    category: 'pantry',
    barcode: '7020097001234',
    registryType: 'personal',
    tags: ['fridge'],
  );

  static final breadProduct = const Product(
    id: 'prod-bread',
    name: 'Grovbrød',
    description: '1 loaf · Pantry',
    userId: userId,
    category: 'bakery',
    barcode: '7035620045678',
    registryType: 'personal',
    tags: ['pantry', 'bakery'],
  );

  static final chickenProduct = const Product(
    id: 'prod-chicken',
    name: 'Kyllingfilet 400 g',
    description: '400 g · Fridge',
    userId: userId,
    category: 'pantry',
    barcode: '7039610012345',
    registryType: 'personal',
    tags: ['fridge'],
  );

  static final cheeseProduct = const Product(
    id: 'prod-cheese',
    name: 'Jarlsberg 700 g',
    description: '700 g · Fridge',
    userId: userId,
    category: 'dairy',
    barcode: '7038010019999',
    registryType: 'personal',
    tags: ['fridge', 'dairy'],
  );

  static final peasProduct = const Product(
    id: 'prod-peas',
    name: 'Frosne erter 750 g',
    description: '750 g · Freezer',
    userId: userId,
    category: 'vegetables',
    barcode: '7035620098765',
    registryType: 'personal',
    tags: ['freezer', 'vegetables'],
  );

  static final oatsProduct = const Product(
    id: 'prod-oats',
    name: 'Havregryn 1 kg',
    description: '1 kg · Pantry',
    userId: userId,
    category: 'pantry',
    barcode: '7040910001122',
    registryType: 'personal',
    tags: ['pantry'],
  );

  static final globalMilkProduct = const Product(
    id: 'global-milk',
    name: 'TINE Lettmelk 1 l',
    description: 'Shared catalog · GTIN 7038010000843 · TINE SA',
    userId: 'global',
    category: 'dairy',
    barcode: '7038010000843',
    isGlobal: true,
    registryType: 'global',
    tags: ['dairy'],
  );

  static StockedProduct stockedMilk([DateTime? now]) => StockedProduct(
    product: milkProduct,
    expiries: [
      ExpiryEntry(quantity: 1, expirationDate: _dayOffset(0, now)),
      ExpiryEntry(
        quantity: 1,
        expirationDate: _dayOffset(4, now),
        estimated: true,
      ),
    ],
  );

  static StockedProduct stockedMince([DateTime? now]) => StockedProduct(
    product: minceProduct,
    expiries: [ExpiryEntry(quantity: 1, expirationDate: _dayOffset(1, now))],
  );

  static StockedProduct stockedBread([DateTime? now]) => StockedProduct(
    product: breadProduct,
    expiries: [ExpiryEntry(quantity: 1, expirationDate: _dayOffset(2, now))],
  );

  static StockedProduct stockedChicken([DateTime? now]) => StockedProduct(
    product: chickenProduct,
    expiries: [ExpiryEntry(quantity: 1, expirationDate: _dayOffset(-1, now))],
  );

  static StockedProduct stockedCheese([DateTime? now]) => StockedProduct(
    product: cheeseProduct,
    expiries: [ExpiryEntry(quantity: 1, expirationDate: _dayOffset(14, now))],
  );

  static StockedProduct stockedPeas([DateTime? now]) => StockedProduct(
    product: peasProduct,
    expiries: [ExpiryEntry(quantity: 2, expirationDate: _dayOffset(92, now))],
  );

  static StockedProduct stockedOats() =>
      StockedProduct(product: oatsProduct, nonExpiringQuantity: 1);

  static StockedProduct globalMilkStocked() =>
      StockedProduct(product: globalMilkProduct);

  static List<StockedProduct> stockedProducts([DateTime? now]) => [
    stockedMilk(now),
    stockedMince(now),
    stockedBread(now),
    stockedChicken(now),
    stockedCheese(now),
    stockedPeas(now),
    stockedOats(),
  ];

  static List<StockedProduct> expiringSoonProducts([DateTime? now]) => [
    stockedMilk(now),
    stockedMince(now),
    stockedBread(now),
  ];

  static List<StockedProduct> expiredProducts([DateTime? now]) => [
    stockedChicken(now),
  ];

  static List<Product> allProducts() => [
    milkProduct,
    minceProduct,
    breadProduct,
    chickenProduct,
    cheeseProduct,
    peasProduct,
    oatsProduct,
    globalMilkProduct,
  ];

  static const fridgeCollection = Collection(
    id: 'col-fridge',
    name: 'Fridge',
    productIds: ['prod-milk', 'prod-mince', 'prod-chicken', 'prod-cheese'],
    userId: userId,
    type: CollectionType.inventory,
  );

  static const pantryCollection = Collection(
    id: 'col-pantry',
    name: 'Pantry',
    productIds: ['prod-bread', 'prod-oats'],
    userId: userId,
    type: CollectionType.inventory,
  );

  static const freezerCollection = Collection(
    id: 'col-freezer',
    name: 'Freezer',
    productIds: ['prod-peas'],
    userId: userId,
    type: CollectionType.inventory,
  );

  static const weekendShoppingCollection = Collection(
    id: 'col-helg',
    name: 'Helg',
    productIds: ['prod-milk', 'prod-chicken'],
    userId: userId,
    type: CollectionType.shoppingList,
    textItems: {
      'text_egg': ShoppingTextItem(name: 'Egg (12 pc)', quantity: 12),
      'text_bananas': ShoppingTextItem(name: 'Bananer (6 pc)', quantity: 6),
      'text_coffee': ShoppingTextItem(name: 'Kaffe (1 pack)'),
    },
  );

  static const List<Collection> collections = [
    fridgeCollection,
    pantryCollection,
    freezerCollection,
    weekendShoppingCollection,
  ];

  static List<StockedProduct> shoppingItems([DateTime? now]) => [
    StockedProduct(
      product: const Product(
        id: 'shop-eggs',
        name: 'Egg',
        description: '12 pc · Coop',
        userId: userId,
        category: 'dairy',
      ),
      nonExpiringQuantity: 12,
    ),
    StockedProduct(
      product: const Product(
        id: 'shop-bananas',
        name: 'Bananer',
        description: '6 pc · Frukt & grønt',
        userId: userId,
        category: 'fruits',
      ),
      nonExpiringQuantity: 6,
    ),
    StockedProduct(
      product: const Product(
        id: 'shop-coffee',
        name: 'Kaffe',
        description: '1 pack · Filterkaffe',
        userId: userId,
        category: 'pantry',
      ),
      nonExpiringQuantity: 1,
    ),
  ];

  static const dashboardInsights = DashboardInsights(
    productCount: 24,
    expiringSoonCount: 3,
    expiredCount: 1,
    hasExpiries: true,
    shoppingListCount: 1,
    shoppingListItemCount: 5,
    receiptCount: 4,
    recentReceiptItemCount: 11,
  );

  static const emptyInsights = DashboardInsights();

  static WasteInsight wasteInsight([DateTime? now]) {
    final anchor = now ?? clock.now();
    return WasteInsight(
      current: const UsageTotals(used: 22, discarded: 2),
      previous: const UsageTotals(used: 18, discarded: 4),
      topDiscarded: const [
        (category: 'dairy', quantity: 1),
        (category: 'bakery', quantity: 1),
      ],
      weeks: [
        for (var i = 3; i >= 0; i--)
          (
            start: anchor.subtract(Duration(days: i * 7 + 7)),
            totals: UsageTotals(used: 5 + i, discarded: i == 0 ? 1 : 0),
          ),
      ],
    );
  }

  static List<ReceiptRecord> receipts([DateTime? now]) {
    final anchor = now ?? clock.now();
    return [
      ReceiptRecord(
        id: 'receipt:rema1000:rec-1',
        provider: 'rema1000',
        externalId: 'rec-1',
        occurredAt: anchor.subtract(const Duration(days: 1)),
        itemCount: 11,
        productIds: [milkProduct.id, cheeseProduct.id],
        store: 'Rema 1000 Lade',
      ),
      ReceiptRecord(
        id: 'receipt:coop:rec-2',
        provider: 'coop',
        externalId: 'rec-2',
        occurredAt: anchor.subtract(const Duration(days: 5)),
        itemCount: 7,
        productIds: [breadProduct.id],
        store: 'Coop Mega',
      ),
    ];
  }

  static List<ShoppingSuggestion> shoppingSuggestions([DateTime? now]) {
    final anchor = now ?? clock.now();
    return [
      ShoppingSuggestion(
        product: milkProduct.snapshot,
        suggestedQuantity: 2,
        reason: ShoppingSuggestionReason.frequentPurchase,
        score: 0.92,
        averageIntervalDays: 5,
        lastConsumedAt: anchor.subtract(const Duration(days: 1)),
      ),
      ShoppingSuggestion(
        product: const ProductSnapshot(
          productId: ProductId('prod-butter'),
          name: 'Smør',
          category: 'dairy',
        ),
        suggestedQuantity: 1,
        reason: ShoppingSuggestionReason.depleted,
        score: 0.85,
      ),
      ShoppingSuggestion(
        product: chickenProduct.snapshot,
        suggestedQuantity: 1,
        reason: ShoppingSuggestionReason.expiringSoon,
        score: 0.78,
      ),
    ];
  }

  static List<InventoryEntry> inventoryEntries([DateTime? now]) => [
    InventoryEntry(
      id: const InventoryEntryId('entry-milk-1'),
      ownerId: userOwner,
      product: milkProduct.snapshot,
      quantity: 1,
      expiryDate: utcCalendarDay(_dayOffset(0, now)),
      locationId: fridgeCollection.id,
      legacyProductId: milkProduct.id,
    ),
    InventoryEntry(
      id: const InventoryEntryId('entry-mince-1'),
      ownerId: userOwner,
      product: minceProduct.snapshot,
      quantity: 1,
      expiryDate: utcCalendarDay(_dayOffset(1, now)),
      locationId: fridgeCollection.id,
      legacyProductId: minceProduct.id,
    ),
    InventoryEntry(
      id: const InventoryEntryId('entry-bread-1'),
      ownerId: userOwner,
      product: breadProduct.snapshot,
      quantity: 1,
      expiryDate: utcCalendarDay(_dayOffset(2, now)),
      locationId: pantryCollection.id,
      legacyProductId: breadProduct.id,
    ),
    InventoryEntry(
      id: const InventoryEntryId('entry-chicken-1'),
      ownerId: userOwner,
      product: chickenProduct.snapshot,
      quantity: 1,
      expiryDate: utcCalendarDay(_dayOffset(-1, now)),
      locationId: fridgeCollection.id,
      legacyProductId: chickenProduct.id,
    ),
    InventoryEntry(
      id: const InventoryEntryId('entry-cheese-1'),
      ownerId: userOwner,
      product: cheeseProduct.snapshot,
      quantity: 1,
      expiryDate: utcCalendarDay(_dayOffset(14, now)),
      locationId: fridgeCollection.id,
      legacyProductId: cheeseProduct.id,
    ),
    InventoryEntry(
      id: const InventoryEntryId('entry-peas-1'),
      ownerId: userOwner,
      product: peasProduct.snapshot,
      quantity: 2,
      expiryDate: utcCalendarDay(_dayOffset(92, now)),
      locationId: freezerCollection.id,
      legacyProductId: peasProduct.id,
    ),
    InventoryEntry(
      id: const InventoryEntryId('entry-oats-1'),
      ownerId: userOwner,
      product: oatsProduct.snapshot,
      quantity: 1,
      locationId: pantryCollection.id,
      legacyProductId: oatsProduct.id,
    ),
  ];

  static List<CatalogEntry> personalCatalogEntries() => [
    CatalogEntry(
      id: milkProduct.id,
      ownerId: userOwner,
      name: milkProduct.name,
      barcode: milkProduct.barcode,
      brand: 'TINE',
      category: milkProduct.category,
      defaultShelfLifeDays: 7,
      unit: 'l',
      globalProductId: globalMilkProduct.id,
      tags: milkProduct.tags,
    ),
    CatalogEntry(
      id: cheeseProduct.id,
      ownerId: userOwner,
      name: cheeseProduct.name,
      barcode: cheeseProduct.barcode,
      brand: 'TINE',
      category: cheeseProduct.category,
      defaultShelfLifeDays: 30,
      unit: 'g',
      tags: cheeseProduct.tags,
    ),
  ];

  static List<CatalogEntry> globalCatalogEntries() => [
    CatalogEntry(
      id: globalMilkProduct.id,
      ownerId: globalOwner,
      name: 'TINE Lettmelk 1 l',
      barcode: '7038010000843',
      brand: 'TINE',
      category: 'dairy',
      defaultShelfLifeDays: 7,
      unit: 'l',
      source: 'open_food_facts',
    ),
    const CatalogEntry(
      id: 'global-jarlsberg',
      ownerId: globalOwner,
      name: 'Jarlsberg 700 g',
      barcode: '7038010019999',
      brand: 'TINE',
      category: 'dairy',
      defaultShelfLifeDays: 30,
      unit: 'g',
      source: 'open_food_facts',
    ),
  ];

  static List<CatalogCandidate> catalogReviewCandidates([DateTime? now]) {
    final anchor = now ?? clock.now();
    return [
      CatalogCandidate(
        id: 'cand-1',
        entry: const CatalogEntry(
          id: 'cand-1',
          ownerId: userOwner,
          name: 'Grovbrød Hjemmebakt',
          barcode: '7035620045678',
          brand: 'Mesterbakeren',
          category: 'bakery',
          defaultShelfLifeDays: 4,
          unit: 'loaf',
        ),
        status: CatalogCandidateStatus.pending,
        submittedAt: anchor.subtract(const Duration(hours: 6)),
      ),
      CatalogCandidate(
        id: 'cand-2',
        entry: const CatalogEntry(
          id: 'cand-2',
          ownerId: userOwner,
          name: 'Lettrømme 3 dl',
          barcode: '7038010055555',
          brand: 'TINE',
          category: 'dairy',
          defaultShelfLifeDays: 14,
          unit: 'dl',
        ),
        status: CatalogCandidateStatus.unverified,
        submittedAt: anchor.subtract(const Duration(days: 1)),
      ),
    ];
  }

  static List<DraftBatch> draftBatches([DateTime? now]) => [
    DraftBatch(quantity: 1, expiryDate: _dayOffset(0, now)),
    DraftBatch(quantity: 2, expiryDate: _dayOffset(4, now), estimated: true),
  ];

  static List<ActivityEntry> activityEntries([DateTime? now]) {
    final anchor = now ?? clock.now();
    final events = [
      InboxEvent(
        id: 'receipt:rema:101',
        source: 'receipt',
        receivedAt: anchor.subtract(const Duration(hours: 3)),
        occurredAt: anchor.subtract(const Duration(hours: 3)),
        payload: {
          'store': 'Rema 1000 Lade',
          'itemCount': 11,
          'productIds': [milkProduct.id, cheeseProduct.id],
        },
      ),
      InboxEvent(
        id: 'userCommand:app:201',
        source: 'userCommand',
        receivedAt: anchor.subtract(const Duration(days: 1)),
        occurredAt: anchor.subtract(const Duration(days: 1)),
        payload: {
          'type': InventoryCommandType.consumed.name,
          'productId': milkProduct.id,
          'productName': milkProduct.name,
          'quantity': 1,
        },
      ),
      InboxEvent(
        id: 'userCommand:app:202',
        source: 'userCommand',
        receivedAt: anchor.subtract(const Duration(days: 2)),
        occurredAt: anchor.subtract(const Duration(days: 2)),
        payload: {
          'type': InventoryCommandType.discarded.name,
          'productId': chickenProduct.id,
          'productName': chickenProduct.name,
          'quantity': 1,
        },
      ),
    ];
    return ActivityEntry.fromEvents(events);
  }

  static List<ActivityFeedEntry> domainActivityEntries([DateTime? now]) {
    final anchor = now ?? clock.now();
    return [
      ActivityFeedEntry(
        eventId: 'evt-1',
        ownerId: userOwner,
        occurredAt: anchor.subtract(const Duration(hours: 2)),
        kind: ActivityKind.consumed,
        summaryName: milkProduct.name,
        quantity: 1,
        sourceEvent: StockConsumed(
          eventId: 'evt-1',
          ownerId: userOwner,
          occurredAt: anchor.subtract(const Duration(hours: 2)),
          operationId: const OperationId('op-1'),
          lines: [StockLine(product: milkProduct.snapshot, quantity: 1)],
        ),
      ),
      ActivityFeedEntry(
        eventId: 'evt-2',
        ownerId: userOwner,
        occurredAt: anchor.subtract(const Duration(days: 1)),
        kind: ActivityKind.discarded,
        summaryName: chickenProduct.name,
        quantity: 1,
        sourceEvent: StockDiscarded(
          eventId: 'evt-2',
          ownerId: userOwner,
          occurredAt: anchor.subtract(const Duration(days: 1)),
          operationId: const OperationId('op-2'),
          lines: [StockLine(product: chickenProduct.snapshot, quantity: 1)],
        ),
      ),
    ];
  }
}
