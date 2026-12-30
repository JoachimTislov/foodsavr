/// Headless composition root for running FoodSavr's core app logic in pure Dart.
///
/// Wires all seven domains (`catalog`, `inventory`, `shopping_lists`,
/// `history`, `insights`, `suggestions`, `intake`) plus `core`'s universal
/// [IngestionPipeline] behind one deep module. Supports offline/local
/// persistence via [AppRuntime.local] (in-memory or JSON file) and plugs into
/// remote/emulator backends via [AppRuntime.custom].
library;

import 'package:clock/clock.dart';
import 'package:contracts/domain_event.dart';
import 'package:contracts/domain_lifecycle.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/portability.dart';
import 'package:contracts/product_snapshot.dart';
import 'package:contracts/stock_line.dart';
import 'package:core/core.dart';

import '../../catalog.dart';
import '../../events.dart';
import '../../history.dart';
import '../../insights.dart';
import '../../intake.dart';
import '../../inventory.dart';
import '../../shopping_lists.dart';
import '../../storage.dart';
import '../../suggestions.dart';
import 'local_catalog_api.dart';
import 'local_domain_lifecycle.dart';
import 'local_history_api.dart';
import 'local_inventory_api.dart';
import 'local_portability.dart';
import 'local_shared_catalog_api.dart';
import 'local_shopping_lists_api.dart';
import 'local_state_store.dart';
import 'local_workspace_snapshot.dart';

/// Result of running free text through the ingestion pipeline and optionally
/// committing it to inventory.
final class IntakeIngestResult {
  const IntakeIngestResult({
    required this.pipelineResult,
    required this.committed,
    this.entry,
    this.inferredExpiryDate,
  });

  final PipelineResult pipelineResult;
  final bool committed;
  final InventoryEntry? entry;
  final DateTime? inferredExpiryDate;
}

/// High-level workspace summary combining inventory, expiring items, shopping
/// lists, waste insights, and top shopping suggestions.
final class WorkspaceSummary {
  const WorkspaceSummary({
    required this.ownerId,
    required this.inStockEntryCount,
    required this.totalUnitsInStock,
    required this.expiringSnapshot,
    required this.uncheckedShoppingCount,
    required this.pendingBuyCount,
    required this.wasteProjection,
    required this.topSuggestions,
    required this.catalogCount,
  });

  final OwnerId ownerId;
  final int inStockEntryCount;
  final int totalUnitsInStock;
  final ExpiringSnapshot expiringSnapshot;
  final int uncheckedShoppingCount;
  final int pendingBuyCount;
  final WasteProjection wasteProjection;
  final List<ShoppingSuggestion> topSuggestions;
  final int catalogCount;
}

/// Complete pure-Dart runtime composing all FoodSavr domains.
class AppRuntime {
  /// Constructs a runtime with custom domain adapters (e.g., Firestore/emulator
  /// or remote BFF adapters) while reusing the same derived engines and intake
  /// pipeline.
  AppRuntime.custom({
    required this.catalog,
    required this.sharedCatalog,
    required this.inventory,
    required this.inventoryEntries,
    required this.shoppingLists,
    required this.shoppingBuy,
    required this.pendingOutbox,
    required this.history,
    required this.eventBus,
    required this.kvStore,
    required this.lifecycle,
    InsightsApi? insights,
    SuggestionsApi? suggestions,
    IngestionPipeline? pipeline,
    IntakeReceiptLineTracker? receiptTracker,
    SessionDuplicateGuard? duplicateGuard,
    List<ExportContributor> exportContributors = const [],
    List<ErasureHandler> erasureHandlers = const [],
    Clock? clock,
    Future<void> Function()? onFlush,
    void Function()? onReset,
  }) : clock = clock ?? const Clock(),
       pipeline = pipeline ?? IngestionPipeline(),
       receiptTracker = receiptTracker ?? SessionReceiptLineTracker(),
       duplicateGuard =
           duplicateGuard ??
           SessionDuplicateGuard(const CoreIntakeDuplicateDetector()),
       exportContributors = List.unmodifiable(exportContributors),
       erasureHandlers = List.unmodifiable(erasureHandlers),
       _onFlush = onFlush,
       _onReset = onReset {
    this.insights =
        insights ??
        HistoryInsightsApi(history, inventoryEntries, clock: this.clock);
    this.suggestions =
        suggestions ??
        DerivedSuggestionsApi(
          history,
          inventoryEntries,
          catalog,
          kvStore,
          clock: this.clock,
        );
  }

  /// Creates an offline/local runtime backed by [store] (defaults to an
  /// ephemeral [MemoryStateStore]).
  ///
  /// When [seedIfEmpty] is true and the loaded store has no state, seeds
  /// deterministic demo data for [seedOwnerId] (default `local-owner`).
  static Future<AppRuntime> local({
    LocalStateStore? store,
    Clock? clock,
    DomainLifecycle? lifecycle,
    CatalogLookupRegistry? lookupRegistry,
    bool seedIfEmpty = false,
    OwnerId seedOwnerId = const OwnerId('local-owner'),
    void Function(String message)? onWarning,
  }) async {
    final effectiveClock = clock ?? const Clock();
    final effectiveStore = store ?? MemoryStateStore();
    final loaded =
        await effectiveStore.load() ?? const LocalWorkspaceSnapshot();

    late final LocalCatalogApi localCatalog;
    late final LocalSharedCatalogApi localSharedCatalog;
    late final LocalInventoryApi localInventory;
    late final LocalShoppingListsApi localShopping;
    late final LocalHistoryApi localHistory;
    late final InMemoryLocalKeyValueStore localKv;

    var autoPersist = true;
    Future<void> persistNow() async {
      if (!autoPersist) return;
      await effectiveStore.save(
        LocalWorkspaceSnapshot(
          personalCatalog: localCatalog.exportPersonal(),
          globalCatalog: localCatalog.exportGlobal(),
          catalogCandidates: localCatalog.exportCandidates(),
          sharedCatalogRecords: localSharedCatalog.exportRecords(),
          inventoryEntries: localInventory.exportEntries(),
          inventoryEffects: localInventory.exportEffects(),
          nextInventorySeq: localInventory.nextSeq,
          shoppingEntries: localShopping.exportEntries(),
          pendingBuys: localShopping.exportPending(),
          nextShoppingSeq: localShopping.nextSeq,
          historyEvents: localHistory.exportEvents(),
          purchaseCaptureByOwner: localHistory.exportPurchaseCapture(),
          kvStore: localKv.snapshot(),
        ),
      );
    }

    localKv = InMemoryLocalKeyValueStore(initial: loaded.kvStore);
    final effectiveLifecycle =
        lifecycle ??
        LocalDomainLifecycle(store: localKv, onChanged: persistNow);
    await effectiveLifecycle.load();
    localHistory = LocalHistoryApi(
      initialEvents: loaded.historyEvents,
      initialPurchaseCapture: loaded.purchaseCaptureByOwner,
      onChanged: persistNow,
    );
    final bus = InMemoryDomainEventBus(
      subscribers: [HistoryEventSubscriber(localHistory)],
      onWarning: onWarning,
    );
    localCatalog = LocalCatalogApi(
      registry: lookupRegistry,
      personalEntries: loaded.personalCatalog,
      globalEntries: loaded.globalCatalog,
      initialCandidates: loaded.catalogCandidates,
      clock: effectiveClock,
      onChanged: persistNow,
    );
    localSharedCatalog = LocalSharedCatalogApi(
      initialRecords: loaded.sharedCatalogRecords,
      onChanged: persistNow,
    );
    localInventory = LocalInventoryApi(
      eventBus: bus,
      lifecycle: effectiveLifecycle,
      clock: effectiveClock,
      initialEntries: loaded.inventoryEntries,
      initialEffects: loaded.inventoryEffects,
      nextSeq: loaded.nextInventorySeq,
      onChanged: persistNow,
    );
    localShopping = LocalShoppingListsApi(
      inventory: localInventory,
      eventBus: bus,
      lifecycle: effectiveLifecycle,
      clock: effectiveClock,
      initialEntries: loaded.shoppingEntries,
      initialPending: loaded.pendingBuys,
      nextSeq: loaded.nextShoppingSeq,
      onChanged: persistNow,
    );
    final localSuggestionsPortability = LocalSuggestionsPortability(
      localKv,
      onChanged: persistNow,
    );

    final runtime = AppRuntime.custom(
      catalog: localCatalog,
      sharedCatalog: localSharedCatalog,
      inventory: localInventory,
      inventoryEntries: localInventory,
      shoppingLists: localShopping,
      shoppingBuy: localShopping,
      pendingOutbox: localShopping,
      history: localHistory,
      eventBus: bus,
      kvStore: localKv,
      lifecycle: effectiveLifecycle,
      exportContributors: [
        localCatalog,
        localInventory,
        localShopping,
        localHistory,
        localSuggestionsPortability,
      ],
      erasureHandlers: [
        localInventory,
        localShopping,
        localCatalog,
        localHistory,
        localSuggestionsPortability,
      ],
      clock: effectiveClock,
      onFlush: () async {
        final prev = autoPersist;
        autoPersist = true;
        try {
          await persistNow();
        } finally {
          autoPersist = prev;
        }
      },
      onReset: () {
        localCatalog.clear();
        localSharedCatalog.clear();
        localInventory.clear();
        localShopping.clear();
        localHistory.clear();
        localKv.clearAll();
      },
    );

    if (seedIfEmpty && loaded.isEmpty) {
      autoPersist = false;
      try {
        await runtime.seedDemoData(seedOwnerId);
      } finally {
        autoPersist = true;
      }
      await runtime.flush();
    }

    return runtime;
  }

  final CatalogApi catalog;
  final SharedCatalogApi sharedCatalog;
  final InventoryApi inventory;
  final InventoryEntryApi inventoryEntries;
  final ShoppingListsApi shoppingLists;
  final ShoppingBuyApi shoppingBuy;
  final PendingOutboxApi pendingOutbox;
  final HistoryApi history;
  late final InsightsApi insights;
  late final SuggestionsApi suggestions;
  final DomainEventBus eventBus;
  final LocalKeyValueStore kvStore;
  final DomainLifecycle lifecycle;
  final IngestionPipeline pipeline;
  final IntakeReceiptLineTracker receiptTracker;
  final SessionDuplicateGuard duplicateGuard;
  final List<ExportContributor> exportContributors;
  final List<ErasureHandler> erasureHandlers;
  final Clock clock;

  final Future<void> Function()? _onFlush;
  final void Function()? _onReset;

  /// Flushes pending state to the underlying store, if any.
  Future<void> flush() async {
    await _onFlush?.call();
  }

  /// Exports every registered domain's portable data for [ownerId].
  Future<List<ExportSection>> exportOwnerData(OwnerId ownerId) async {
    final sections = <ExportSection>[];
    for (final contributor in exportContributors) {
      sections.add(await contributor.export(ownerId));
    }
    return sections;
  }

  /// Erases every registered domain's data for [ownerId] and flushes state.
  ///
  /// Safe to repeat: running erasure when nothing remains succeeds.
  Future<void> eraseOwnerData(OwnerId ownerId) async {
    for (final handler in erasureHandlers) {
      await handler.erase(ownerId);
    }
    await suggestions.invalidateCache(ownerId);
    await flush();
  }

  /// Runs [rawText] through `packages/core`'s [IngestionPipeline] against the
  /// owner's personal and global catalogs.
  Future<PipelineResult> parseIntakeText(
    OwnerId ownerId,
    String rawText,
  ) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(
        rawText,
        'rawText',
        'Input text cannot be empty',
      );
    }
    final (catalogProducts, _) = await _loadCatalogForMatching(ownerId);
    final now = clock.now().toUtc();
    final input = LineItem(
      id: 'intake:${now.microsecondsSinceEpoch}',
      rawName: trimmed,
      source: IngestionSource.freeText,
      registeredAt: now,
    );
    return pipeline.process(input, catalogProducts);
  }

  /// Runs [rawText] through the universal ingestion pipeline and, when
  /// [commit] is true, adds the resulting batch to inventory.
  Future<IntakeIngestResult> ingestText(
    OwnerId ownerId,
    String rawText, {
    bool commit = false,
    DateTime? expiryOverride,
    String? locationId,
    OperationId? operationId,
  }) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(
        rawText,
        'rawText',
        'Input text cannot be empty',
      );
    }
    final (catalogProducts, catalogById) = await _loadCatalogForMatching(
      ownerId,
    );
    final now = clock.now().toUtc();
    final input = LineItem(
      id: 'intake:${now.microsecondsSinceEpoch}',
      rawName: trimmed,
      source: IngestionSource.freeText,
      registeredAt: now,
    );
    final result = pipeline.process(input, catalogProducts);
    final matched = result.match.product;
    final matchedEntry = matched == null ? null : catalogById[matched.id];
    final today = utcCalendarDay(now);
    final effectiveShelfLifeDays =
        result.shelfLifeDays ?? matchedEntry?.defaultShelfLifeDays;
    final inferredExpiry = effectiveShelfLifeDays == null
        ? null
        : today.add(Duration(days: effectiveShelfLifeDays));

    if (!commit) {
      return IntakeIngestResult(
        pipelineResult: result,
        committed: false,
        inferredExpiryDate: inferredExpiry,
      );
    }

    final normalized = result.item.normalizedName.trim();
    final name = normalized.isEmpty ? result.item.rawName : normalized;
    final productId = matched?.id ?? _slugId(name);
    final snapshot = matchedEntry != null
        ? matchedEntry.toSnapshot()
        : ProductSnapshot(
            productId: ProductId(productId),
            name: matched?.name ?? name,
            barcode: matched?.barcode ?? result.item.barcode,
            unit: result.item.unit.name,
          );

    final qty = result.item.quantity.round() < 1
        ? 1
        : result.item.quantity.round();
    final effectiveExpiry = expiryOverride ?? inferredExpiry;
    final isEstimated = expiryOverride == null && inferredExpiry != null;
    final opId =
        operationId ?? OperationId('intake:${now.microsecondsSinceEpoch}');

    final entry = await inventoryEntries.addEntry(
      ownerId,
      product: snapshot,
      quantity: qty,
      operationId: opId,
      expiryDate: effectiveExpiry,
      estimated: isEstimated,
      registeredAt: now,
      locationId: locationId,
    );
    await suggestions.invalidateCache(ownerId);

    return IntakeIngestResult(
      pipelineResult: result,
      committed: true,
      entry: entry,
      inferredExpiryDate: inferredExpiry,
    );
  }

  Future<(List<CatalogProduct>, Map<String, CatalogEntry>)>
  _loadCatalogForMatching(OwnerId ownerId) async {
    final personal = await catalog.listPersonal(ownerId);
    final global = await catalog.listGlobal();
    final byId = <String, CatalogEntry>{};
    final products = <CatalogProduct>[];
    for (final entry in [...personal, ...global]) {
      if (byId.containsKey(entry.id)) continue;
      byId[entry.id] = entry;
      products.add(
        CatalogProduct(
          id: entry.id,
          name: entry.name,
          barcode: entry.barcode,
          keywords: [
            if (entry.brand != null && entry.brand!.isNotEmpty) entry.brand!,
            if (entry.category != null && entry.category!.isNotEmpty)
              entry.category!,
          ],
        ),
      );
    }
    return (products, byId);
  }

  /// Aggregates a high-level summary across inventory, shopping lists,
  /// insights, and suggestions.
  Future<WorkspaceSummary> getSummary(
    OwnerId ownerId, {
    int expiringWindowDays = 7,
    int wasteWindowDays = 30,
  }) async {
    final now = clock.now().toUtc();
    final entries = await inventoryEntries.listEntries(ownerId);
    final inStock = entries.where((e) => e.quantity > 0).toList();
    final totalUnits = inStock.fold<int>(0, (sum, e) => sum + e.quantity);
    final expiring = await insights.getExpiringSnapshot(
      ownerId,
      windowDays: expiringWindowDays,
    );
    final shopping = await shoppingLists.listEntries(ownerId);
    final unchecked = shopping.where((e) => !e.checked).length;
    final pending = await pendingOutbox.listPending(ownerId);
    final waste = await insights.getWasteProjection(
      ownerId,
      since: now.subtract(Duration(days: wasteWindowDays)),
      until: now,
    );
    final topSuggestions = await suggestions.getShoppingSuggestions(
      ownerId,
      limit: 5,
    );
    final personalCatalog = await catalog.listPersonal(ownerId);

    return WorkspaceSummary(
      ownerId: ownerId,
      inStockEntryCount: inStock.length,
      totalUnitsInStock: totalUnits,
      expiringSnapshot: expiring,
      uncheckedShoppingCount: unchecked,
      pendingBuyCount: pending.length,
      wasteProjection: waste,
      topSuggestions: topSuggestions,
      catalogCount: personalCatalog.length,
    );
  }

  /// Seeds realistic demo catalog, inventory, shopping list, and history data
  /// for [ownerId] so every command and insight can be exercised offline.
  ///
  /// Returns `false` when data already exists and [force] is false.
  Future<bool> seedDemoData(OwnerId ownerId, {bool force = false}) async {
    if (!force) {
      final existingInv = await inventoryEntries.listEntries(ownerId);
      final existingShop = await shoppingLists.listEntries(ownerId);
      final existingCat = await catalog.listPersonal(ownerId);
      if (existingInv.isNotEmpty ||
          existingShop.isNotEmpty ||
          existingCat.isNotEmpty) {
        return false;
      }
    } else {
      _onReset?.call();
    }

    final now = clock.now().toUtc();
    final today = utcCalendarDay(now);

    final catalogSeeds = [
      CatalogEntry(
        id: 'milk-whole',
        ownerId: ownerId,
        name: 'Whole Milk',
        barcode: '7038010009457',
        brand: 'Tine',
        category: 'dairy',
        defaultShelfLifeDays: 7,
        unit: 'L',
      ),
      CatalogEntry(
        id: 'sourdough-bread',
        ownerId: ownerId,
        name: 'Sourdough Bread',
        barcode: '7035620058468',
        brand: 'Local Bakery',
        category: 'bakery',
        defaultShelfLifeDays: 4,
        unit: 'pcs',
      ),
      CatalogEntry(
        id: 'free-range-eggs',
        ownerId: ownerId,
        name: 'Free-Range Eggs',
        barcode: '7040513001234',
        category: 'dairy',
        defaultShelfLifeDays: 21,
        unit: 'pcs',
      ),
      CatalogEntry(
        id: 'baby-spinach',
        ownerId: ownerId,
        name: 'Baby Spinach',
        category: 'vegetables',
        defaultShelfLifeDays: 5,
        unit: 'bag',
      ),
      CatalogEntry(
        id: 'greek-yogurt',
        ownerId: ownerId,
        name: 'Greek Yogurt',
        category: 'dairy',
        defaultShelfLifeDays: 14,
        unit: 'tub',
      ),
      CatalogEntry(
        id: 'bananas',
        ownerId: ownerId,
        name: 'Bananas',
        category: 'fruits',
        defaultShelfLifeDays: 5,
        unit: 'pcs',
      ),
      CatalogEntry(
        id: 'filter-coffee',
        ownerId: ownerId,
        name: 'Filter Coffee',
        barcode: '4006381333931',
        brand: 'Friele',
        category: 'beverages',
        defaultShelfLifeDays: 180,
        unit: 'bag',
      ),
    ];

    final savedById = <String, CatalogEntry>{};
    for (final item in catalogSeeds) {
      final saved = await catalog.savePersonal(item);
      savedById[saved.id] = saved;
    }

    // Current stock: one expired, two expiring soon, three fresh batches.
    await inventoryEntries.addEntry(
      ownerId,
      product: savedById['baby-spinach']!.toSnapshot(),
      quantity: 1,
      operationId: const OperationId('seed:add:spinach'),
      expiryDate: today.subtract(const Duration(days: 1)),
      registeredAt: now.subtract(const Duration(days: 6)),
      locationId: 'fridge',
    );
    await inventoryEntries.addEntry(
      ownerId,
      product: savedById['milk-whole']!.toSnapshot(),
      quantity: 2,
      operationId: const OperationId('seed:add:milk'),
      expiryDate: today.add(const Duration(days: 1)),
      registeredAt: now.subtract(const Duration(days: 5)),
      locationId: 'fridge',
    );
    await inventoryEntries.addEntry(
      ownerId,
      product: savedById['sourdough-bread']!.toSnapshot(),
      quantity: 1,
      operationId: const OperationId('seed:add:bread'),
      expiryDate: today.add(const Duration(days: 3)),
      estimated: true,
      registeredAt: now.subtract(const Duration(days: 1)),
      locationId: 'counter',
    );
    await inventoryEntries.addEntry(
      ownerId,
      product: savedById['free-range-eggs']!.toSnapshot(),
      quantity: 12,
      operationId: const OperationId('seed:add:eggs'),
      expiryDate: today.add(const Duration(days: 14)),
      registeredAt: now.subtract(const Duration(days: 2)),
      locationId: 'fridge',
    );
    await inventoryEntries.addEntry(
      ownerId,
      product: savedById['greek-yogurt']!.toSnapshot(),
      quantity: 2,
      operationId: const OperationId('seed:add:yogurt'),
      expiryDate: today.add(const Duration(days: 10)),
      registeredAt: now.subtract(const Duration(days: 3)),
      locationId: 'fridge',
    );

    // Historical events for realistic waste projection, learned shelf life,
    // and depleted-item smart shopping suggestions (bananas & coffee).
    final bananas = savedById['bananas']!.toSnapshot();
    final milk = savedById['milk-whole']!.toSnapshot();
    final coffee = savedById['filter-coffee']!.toSnapshot();

    final historicalEvents = <DomainEvent>[
      StockAdded(
        eventId: 'seed:hist:bananas-add-1',
        ownerId: ownerId,
        occurredAt: now.subtract(const Duration(days: 14)),
        operationId: const OperationId('seed:hist:bananas-add-1'),
        lines: [StockLine(product: bananas, quantity: 6)],
      ),
      StockConsumed(
        eventId: 'seed:hist:bananas-consume-1',
        ownerId: ownerId,
        occurredAt: now.subtract(const Duration(days: 9)),
        operationId: const OperationId('seed:hist:bananas-consume-1'),
        lines: [StockLine(product: bananas, quantity: 5)],
      ),
      StockDiscarded(
        eventId: 'seed:hist:bananas-discard-1',
        ownerId: ownerId,
        occurredAt: now.subtract(const Duration(days: 8)),
        operationId: const OperationId('seed:hist:bananas-discard-1'),
        lines: [StockLine(product: bananas, quantity: 1)],
      ),
      StockAdded(
        eventId: 'seed:hist:milk-add-1',
        ownerId: ownerId,
        occurredAt: now.subtract(const Duration(days: 12)),
        operationId: const OperationId('seed:hist:milk-add-1'),
        lines: [StockLine(product: milk, quantity: 2)],
      ),
      StockConsumed(
        eventId: 'seed:hist:milk-consume-1',
        ownerId: ownerId,
        occurredAt: now.subtract(const Duration(days: 6)),
        operationId: const OperationId('seed:hist:milk-consume-1'),
        lines: [StockLine(product: milk, quantity: 2)],
      ),
      StockAdded(
        eventId: 'seed:hist:coffee-add-1',
        ownerId: ownerId,
        occurredAt: now.subtract(const Duration(days: 20)),
        operationId: const OperationId('seed:hist:coffee-add-1'),
        lines: [StockLine(product: coffee, quantity: 1)],
      ),
      StockConsumed(
        eventId: 'seed:hist:coffee-consume-1',
        ownerId: ownerId,
        occurredAt: now.subtract(const Duration(days: 3)),
        operationId: const OperationId('seed:hist:coffee-consume-1'),
        lines: [StockLine(product: coffee, quantity: 1)],
      ),
    ];
    for (final event in historicalEvents) {
      await history.record(event);
    }

    // Active shopping list entries.
    await shoppingLists.addEntry(
      ownerId,
      listId: 'default',
      product: bananas,
      quantity: 6,
      notes: 'Ripe ones for smoothies',
    );
    await shoppingLists.addEntry(
      ownerId,
      listId: 'default',
      product: coffee,
      quantity: 1,
    );
    await shoppingLists.addFreeTextEntry(
      ownerId,
      listId: 'default',
      name: 'Oat milk',
      quantity: 2,
    );

    await sharedCatalog.loadSeed([
      SharedCatalogRecord(
        gtin: Gtin('7038010009457'),
        name: 'Whole Milk',
        brand: 'Tine',
        category: 'dairy',
        netContent: 1000,
        unit: 'ml',
        provenance: SharedCatalogProvenance(
          sourceId: 'fixture',
          confidence: 0.9,
          retrievedAt: now,
        ),
      ),
      SharedCatalogRecord(
        gtin: Gtin('7035620058468'),
        name: 'Sourdough Bread',
        brand: 'Local Bakery',
        category: 'bakery',
        netContent: 750,
        unit: 'g',
        provenance: SharedCatalogProvenance(
          sourceId: 'fixture',
          confidence: 0.9,
          retrievedAt: now,
        ),
      ),
      SharedCatalogRecord(
        gtin: Gtin('4006381333931'),
        name: 'Filter Coffee',
        brand: 'Friele',
        category: 'beverages',
        netContent: 250,
        unit: 'g',
        provenance: SharedCatalogProvenance(
          sourceId: 'fixture',
          confidence: 0.9,
          retrievedAt: now,
        ),
      ),
    ]);

    await suggestions.invalidateCache(ownerId);
    await flush();
    return true;
  }
}

String _slugId(String name) {
  final slug = name
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'item' : slug;
}
