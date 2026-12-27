import 'dart:async';
import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/material3_config.dart';
import '../controllers/collection_preferences_controller.dart';
import '../controllers/preferences_controller.dart';
import '../models/action_edge.dart';
import '../controllers/item_selection_controller.dart';
import '../controllers/list_query_state.dart';
import '../models/collection_model.dart';
import '../models/product_model.dart';
import '../models/stocked_product.dart';
import '../constants/product_categories.dart';
import '../app/route_intents.dart';
import '../contracts/contracts.dart';
import '../domains/catalog/api.dart';
import '../domains/intake/api.dart';
import '../domains/inventory/api.dart';
import '../service_locator.dart';
import '../services/bulk_items_service.dart';
import '../services/camera_capability.dart';
import '../services/collection_service.dart';
import '../services/mode_switcher_preferences.dart';
import '../models/custom_mode.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../services/feature_module_registry.dart';
import '../services/owned_stock.dart';
import '../services/product_service.dart';
import '../utils/collection_types.dart';
import '../utils/registration_mirror.dart';
import '../utils/startup_loader.dart';
import '../utils/user_error.dart';
import '../widgets/collection/collection_header.dart';
import '../widgets/collection/delete_collection_sheet.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/retry_scaffold.dart';
import '../widgets/inventory/bulk_actions.dart';
import '../widgets/inventory/selection_bar.dart';
import '../widgets/product/stock_actions.dart';
import 'product_form_view.dart';

/// Base for the focused collection detail screens.
///
/// It owns the state and the actions both collection types share: loading the
/// contents, renaming and deleting the collection, the product list query and
/// selection, and opening a product. Each collection type supplies its own
/// body and floating action button in a subclass.
abstract class CollectionDetailScaffold extends StatefulWidget {
  final Collection collection;

  /// When set, the view is embedded beside a list: it has no back button and
  /// reports an edited collection, or null once it was deleted.
  final ValueChanged<Collection?>? onChanged;

  /// Opens with the title in edit mode, for a collection just created.
  final bool startEditingTitle;

  const CollectionDetailScaffold({
    super.key,
    required this.collection,
    this.onChanged,
    this.startEditingTitle = false,
  });
}

abstract class CollectionDetailState<T extends CollectionDetailScaffold>
    extends State<T> {
  late final ProductService productService = getIt<ProductService>();
  late final CollectionService collectionService = getIt<CollectionService>();
  late final CollectionPreferencesController collectionPreferences =
      getIt<CollectionPreferencesController>();

  /// Account preference for action docking. Views under test that do not
  /// register it keep the trailing default.
  late final PreferencesController? layoutPreferences =
      getIt.isRegistered<PreferencesController>()
      ? getIt<PreferencesController>()
      : null;

  ActionEdge get actionEdge =>
      layoutPreferences?.actionEdge ?? ActionEdge.trailing;

  List<StockedProduct> products = [];
  OwnedStock? _stock;
  bool deleting = false;
  late Collection currentCollection;
  late final ListQueryState query;
  final ItemSelectionController selection = ItemSelectionController();

  /// The inventory domain's entry surface during the cutover (#712):
  /// resolved only when the domain's plugin is registered, so the legacy
  /// view keeps working — and its tests keep passing — without it. Its
  /// adapters implement both interfaces on one object, exactly as the
  /// inventory module's own binding casts them.
  late final InventoryEntryApi? inventoryEntries =
      getIt.isRegistered<InventoryApi>()
      ? getIt<InventoryApi>() as InventoryEntryApi
      : null;

  /// Products with a change that is still being saved.
  final Set<String> busyProductIds = {};
  bool canScan = false;
  bool moving = false;

  bool isTextItem(String id) => currentCollection.textItems.containsKey(id);

  /// The products and, as unsaved stand-ins, the free-text items in the order
  /// they were added, so both are searched, sorted and shown alike.
  List<StockedProduct> get items {
    final textItems = currentCollection.textItems;
    return [
      ...products,
      for (final id in textItems.keys.toList()..sort())
        StockedProduct(
          product: Product(
            id: id,
            name: textItems[id]!.name,
            description: '',
            userId: currentCollection.userId,
            category: ProductCategory.inferFromName(textItems[id]!.name),
          ),
          nonExpiringQuantity: textItems[id]!.quantity,
        ),
    ];
  }

  /// Opens the type-specific add-products flow; true when it added anything.
  Future<bool?> openAddProducts();

  /// The scrollable contents of the type-specific collection.
  Widget buildDetail(BuildContext context);

  /// The type-specific floating action button.
  Widget buildFab(BuildContext context);

  /// Called after fresh contents were loaded, for type-specific extras.
  Future<void> afterContentsLoaded() async {}

  @override
  void initState() {
    super.initState();
    currentCollection = widget.collection;
    if (getIt.isRegistered<OwnedStock>()) {
      _stock = getIt<OwnedStock>();
      _stock!.addListener(_onStockChanged);
    }
    getIt<CameraCapability>().hasCamera().then((value) {
      if (mounted) setState(() => canScan = value);
    });
    query = ListQueryState(
      'collection.${widget.collection.userId}.${widget.collection.id}',
    );
  }

  @override
  void dispose() {
    _stock?.removeListener(_onStockChanged);
    query.dispose();
    selection.dispose();
    super.dispose();
  }

  void _onStockChanged() {
    final stock = _stock;
    if (!mounted || stock == null) return;
    final next = [
      for (final product in products)
        if (!stock.isRemoved(product.id)) product,
    ];
    if (next.length == products.length) return;
    setState(() => products = next);
  }

  Future<void> refreshCollectionAndProducts() async {
    await query.restore();
    if (getIt.isRegistered<ModeSwitcherService>()) {
      getIt<ModeSwitcherService>().applyProjection(
        query,
        currentCollection.type == CollectionType.shoppingList
            ? CustomModeBaseView.shopping
            : CustomModeBaseView.inventory,
      );
    }
    final stock = _stock;
    if (stock != null) {
      final updated = await collectionService.getCollection(
        currentCollection.id,
      );
      if (updated == null) throw StateError('The collection is unavailable.');
      final loadedProducts = await stock.heldIn(updated);
      if (!mounted) return;
      setState(() {
        currentCollection = updated;
        products = loadedProducts;
      });
      await afterContentsLoaded();
      return;
    }
    final updated = await collectionService.getCollection(currentCollection.id);
    if (updated == null) throw StateError('The collection is unavailable.');
    final (collection, loadedProducts) = await collectionService.loadContents(
      updated,
    );
    if (!mounted) return;
    setState(() {
      currentCollection = collection;
      products = [
        for (final product in loadedProducts) StockedProduct(product: product),
      ];
    });
    await afterContentsLoaded();
  }

  Future<void> reloadAndNotify() async {
    await refreshCollectionAndProducts();
    if (mounted) widget.onChanged?.call(currentCollection);
  }

  Future<void> renameCollection(String name) async {
    try {
      final renamed = await collectionService.rename(currentCollection, name);
      if (!mounted) return;
      setState(() => currentCollection = renamed);
      widget.onChanged?.call(renamed);
    } catch (e, stack) {
      showMessage(
        getIt<UserErrors>().message(e, 'collection.saveError'.tr(), stack),
      );
    }
  }

  Future<void> deleteCollection() async {
    setState(() => deleting = true);
    try {
      final source = await collectionService.getCollection(
        currentCollection.id,
      );
      if (source == null) throw StateError('The collection is unavailable.');
      // Another device may have changed the members since this view loaded.
      // Dangling IDs never count; an unconfirmed result never offers fewer
      // choices than the loaded products need.
      var productCount = products.length;
      final stock = _stock;
      if (stock != null && source.type == CollectionType.inventory) {
        try {
          final loadedProducts = await stock.heldIn(source);
          if (!mounted) return;
          setState(() {
            currentCollection = source;
            products = loadedProducts;
          });
          productCount = loadedProducts.length;
        } on Exception {
          // Keep the loaded count.
        }
      } else {
        try {
          final (collection, loadedProducts, :authoritative) =
              await collectionService.resolveContents(source);
          if (!mounted) return;
          setState(() {
            currentCollection = collection;
            products = [
              for (final product in loadedProducts)
                StockedProduct(product: product),
            ];
          });
          productCount = authoritative
              ? loadedProducts.length
              : math.max(productCount, loadedProducts.length);
        } on Exception {
          // Keep the loaded count.
        }
      }
      final inventories =
          source.type == CollectionType.shoppingList || productCount == 0
          ? const <Collection>[]
          : await collectionService.getCollectionsForUser(
              source.userId,
              type: CollectionType.inventory,
            );
      if (!mounted) return;
      final choice = await DeleteCollectionSheet.show(
        context,
        collection: source,
        productCount: productCount,
        destinations: inventories
            .where((item) => item.id != source.id)
            .toList(),
      );
      if (choice == null || !mounted) return;
      if (choice.deleteProducts || choice.destinationId != null) {
        await productService.deleteCollection(
          source,
          destinationId: choice.destinationId,
        );
      } else {
        await collectionService.deleteCollectionOnly(source.id);
        final entries = inventoryEntries;
        if (source.type == CollectionType.inventory && entries != null) {
          final owner = OwnerId(source.userId);
          for (final entry in await entries.listEntries(owner)) {
            if (entry.locationId == source.id) {
              await entries.moveEntry(owner, entry.id, locationId: null);
            }
          }
          stock?.invalidateCache(source.userId);
        }
      }
      // Not awaited: an offline save completes only once the server has it.
      unawaited(collectionPreferences.forgetDefaultInventory(source.id));
      if (!mounted) return;
      final onChanged = widget.onChanged;
      if (onChanged == null) {
        Navigator.of(context).pop(true);
      } else {
        onChanged(null);
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('collection.deleteError'.tr())));
    } finally {
      if (mounted) setState(() => deleting = false);
    }
  }

  void showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Runs [change] unless another change to [productId] is still pending.
  Future<void> changeItem(
    String productId,
    Future<void> Function() change,
  ) async {
    if (!busyProductIds.add(productId)) return;
    // Undo can run after the page was left.
    if (mounted) setState(() {});
    try {
      await change();
    } finally {
      busyProductIds.remove(productId);
      if (mounted) setState(() {});
    }
  }

  Future<void> editProduct(StockedProduct product) async {
    final catalog = getIt.isRegistered<CatalogApi>()
        ? getIt<CatalogApi>()
        : null;
    if (catalog == null) return;
    final registration = await registrationOfLegacyProduct(
      catalog: catalog,
      ownerId: OwnerId(currentCollection.userId),
      product: product.product,
    );
    if (!mounted) return;
    final result = await ProductFormView.show(context, product: registration);
    if (!mounted) return;
    // `true` is a saved edit and the only result that reloads details.
    // `false` is an explicit cancel. `null` is a barrier, drag, or back
    // dismissal. A failed save stays on the sheet, which reports it, and
    // does not complete as a success.
    switch (result) {
      case true:
        await refreshCollectionAndProducts();
      case false:
      case null:
        return;
    }
  }

  Future<void> moveProduct(StockedProduct product) async {
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      currentCollection.type == CollectionType.shoppingList
          ? FeatureModuleIds.shoppingLists
          : FeatureModuleIds.inventory,
    );
    if (!writesOn) return;
    final userId = currentCollection.userId;
    final inventories = await collectionService.getCollectionsForUser(
      userId,
      type: CollectionType.inventory,
    );
    if (!mounted || inventories.isEmpty) return;
    final destination = await showDialog<Collection>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('collection.moveDestination'.tr()),
        children: [
          for (final inventory in inventories)
            if (inventory.id != currentCollection.id)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, inventory),
                child: Text(inventory.name),
              ),
        ],
      ),
    );
    if (destination == null || !mounted) return;
    final stillWrites = FeatureModuleScope.isEnabled(
      context,
      currentCollection.type == CollectionType.shoppingList
          ? FeatureModuleIds.shoppingLists
          : FeatureModuleIds.inventory,
    );
    if (!stillWrites) return;
    await changeItem(product.id, () async {
      try {
        await collectionService.moveProduct(
          currentCollection.id,
          destination.id,
          product.id,
          onRejected: () => unawaited(reportRejectedMove()),
        );
      } catch (_) {
        showMessage('collection.moveError'.tr());
        return;
      }
      await clearTick(product.id);
      if (mounted) await refreshCollectionAndProducts();
    });
  }

  /// The server's rejection rolls the move back, so the list is reloaded.
  Future<void> reportRejectedMove() async {
    showMessage('collection.moveError'.tr());
    try {
      if (mounted) await refreshCollectionAndProducts();
    } catch (_) {
      showMessage('collection.errorLoadingProducts'.tr());
    }
  }

  Future<void> duplicateProduct(StockedProduct product) async {
    final userId = currentCollection.userId;
    final inventories = await collectionService.getCollectionsForUser(
      userId,
      type: CollectionType.inventory,
    );
    if (!mounted || inventories.isEmpty) return;
    final destination = inventories.firstWhere(
      (item) => item.id != currentCollection.id,
      orElse: () => inventories.first,
    );
    await changeItem(product.id, () async {
      try {
        await createInCollection(
          product.product.copyWith(id: ''),
          destination.id,
          isInventory: true,
        );
      } catch (_) {
        showMessage('collection.duplicateError'.tr());
        return;
      }
      showMessage('product.barcodeCreated'.tr());
    });
  }

  /// Saves [draft] as a personal catalog entry in [collectionId]. It is
  /// deleted again if it cannot be added, so a retry leaves no stray copy.
  Future<Product> createInCollection(
    Product draft,
    String collectionId, {
    bool? isInventory,
  }) async {
    if (getIt.isRegistered<CatalogApi>()) {
      final catalog = getIt<CatalogApi>();
      final owner = OwnerId(draft.userId);
      final saved = await catalog.savePersonal(
        CatalogEntry(
          id: '',
          ownerId: owner,
          name: draft.name,
          barcode: draft.barcode,
          category: draft.category,
          imageUrl: draft.imageUrl,
          notes: draft.description.isEmpty ? null : draft.description,
          tags: draft.tags,
        ),
      );
      final product = draft.copyWith(id: saved.id);
      final targetIsInventory =
          isInventory ?? (currentCollection.type == CollectionType.inventory);
      InventoryEntry? placed;
      try {
        if (targetIsInventory && inventoryEntries != null) {
          placed = await inventoryEntries!.addEntry(
            owner,
            product: saved.toSnapshot(),
            quantity: 1,
            operationId: OperationId(
              'dup-$collectionId-${saved.id}-${DateTime.now().microsecondsSinceEpoch}',
            ),
            locationId: collectionId,
          );
        }
        await collectionService.addProductToCollection(collectionId, saved.id);
      } catch (_) {
        if (placed != null) {
          await inventoryEntries!.deleteEntry(owner, placed.id);
        }
        await catalog.deletePersonal(owner, saved.id);
        rethrow;
      }
      return product;
    }
    final saved = await productService.createProduct(draft);
    try {
      await collectionService.addProductToCollection(collectionId, saved.id);
    } catch (_) {
      await productService.deleteProduct(saved.id);
      rethrow;
    }
    return saved;
  }

  Future<void> deleteProduct(StockedProduct product) =>
      changeItem(product.id, () async {
        final stock = _stock;
        if (stock != null) {
          await stock.remove(currentCollection.userId, product.id);
        }
        await productService.deleteProduct(product.id);
        await clearTick(product.id);
        if (mounted) await refreshCollectionAndProducts();
      });

  Future<void> navigateToProductDetail(StockedProduct product) async {
    final result = await getIt<IntentRoutes>().open<bool>(
      context,
      ProductIntent(product.snapshot),
    );
    if (result == true && mounted) {
      await refreshCollectionAndProducts();
      if (mounted) widget.onChanged?.call(currentCollection);
    }
  }

  /// Clears the type-specific tick of an item that left the list.
  Future<void> clearTick(String id) async {}

  /// Applies one entry-level stock change to a single independent entry
  /// (#712 ACs 1-3): discarding or consuming touches only [entry] — the
  /// product registration and the same product's other entries stay
  /// exactly as they were.
  Future<void> changeInventoryEntry(
    InventoryEntry entry, {
    required bool discard,
  }) {
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return Future<void>.value();
    }
    final api = inventoryEntries;
    if (api == null) return Future<void>.value();
    return changeItem(entry.id.value, () async {
      final operationId = OperationId(
        'ui-${discard ? 'discard' : 'consume'}-'
        '${entry.id.value}-${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        if (discard) {
          await api.discardEntry(
            entry.ownerId,
            entry.id,
            quantity: 1,
            operationId: operationId,
          );
        } else {
          await api.consumeEntry(
            entry.ownerId,
            entry.id,
            quantity: 1,
            operationId: operationId,
          );
        }
      } on Object {
        showMessage('common.somethingWentWrong'.tr());
        return;
      }
      if (mounted) await refreshCollectionAndProducts();
    });
  }

  /// Embedded views and windows with breadcrumbs need no back button.
  bool hasBackButton(BuildContext context) =>
      widget.onChanged == null &&
      !AppBreadcrumbs.handlesBack(context) &&
      (ModalRoute.of(context)?.impliesAppBarDismissal ?? false);

  Future<void> changeSelected(
    List<StockedProduct> shown, {
    required bool move,
  }) async {
    final ids = selection.among(shown.map((item) => item.id));
    final textIds = ids.where(isTextItem).toSet();
    final actions = BulkActions(
      getIt<BulkItemsService>(),
      collectionService,
      getIt<UserErrors>(),
    );
    Future<void> reload() async {
      try {
        if (mounted) await reloadAndNotify();
      } catch (_) {
        showMessage('collection.errorLoadingProducts'.tr());
      }
    }

    final bool done;
    if (move) {
      final writesOn = FeatureModuleScope.isEnabled(
        context,
        currentCollection.type == CollectionType.shoppingList
            ? FeatureModuleIds.shoppingLists
            : FeatureModuleIds.inventory,
      );
      if (!writesOn) return;
      // A second tap must not open another destination dialog.
      if (moving) return;
      moving = true;
      try {
        done = await actions.move(
          context,
          userId: currentCollection.userId,
          productIds: ids,
          fromId: currentCollection.id,
          moduleId: currentCollection.type == CollectionType.shoppingList
              ? FeatureModuleIds.shoppingLists
              : FeatureModuleIds.inventory,
          onStart: selection.clear,
          onChanged: () => unawaited(reload()),
        );
      } finally {
        moving = false;
      }
    } else {
      done = await actions.delete(
        context,
        userId: currentCollection.userId,
        productIds: ids.difference(textIds),
        listId: currentCollection.id,
        textItemIds: textIds,
        onStart: selection.clear,
        onChanged: () => unawaited(reload()),
      );
    }
    if (!done) return;
    for (final id in ids) {
      await clearTick(id);
    }
  }

  /// The selection bar, shared by both collection types.
  Widget buildSelectionBar(List<StockedProduct> shown) {
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      currentCollection.type == CollectionType.shoppingList
          ? FeatureModuleIds.shoppingLists
          : FeatureModuleIds.inventory,
    );
    return SelectionBar(
      selection: selection,
      items: shown,
      expiringSoonDays: collectionPreferences.expiringSoonDays,
      byStatus:
          currentCollection.type != CollectionType.shoppingList &&
          FeatureModuleScope.isEnabled(
            context,
            FeatureModuleIds.expiryTracking,
          ),
      // Free-text items exist only on their shopping list.
      onMove:
          writesOn && !selection.among(shown.map((p) => p.id)).any(isTextItem)
          ? () => changeSelected(shown, move: true)
          : null,
      onDelete: () => changeSelected(shown, move: false),
      actionEdge: actionEdge,
    );
  }

  @override
  Widget build(BuildContext context) => RetryScaffold(
    errorMessage: 'collection.errorLoadingProducts'.tr(),
    onRefresh: refreshCollectionAndProducts,
    onFirstLoad: () {
      if (getIt.isRegistered<StartupLoaderGate>()) {
        getIt<StartupLoaderGate>().ready();
      }
    },
    fetchOnInit: true,
    isBodyScrollable: true,
    floatingActionButton: buildFab(context),
    body: ListenableBuilder(
      listenable: Listenable.merge([
        query,
        collectionPreferences,
        selection,
        ?layoutPreferences,
      ]),
      builder: (context, _) => buildDetail(context),
    ),
  );

  /// Keeps the floating button clear of the last rows.
  Widget buildFabClearance() => const SliverToBoxAdapter(
    child: SizedBox(height: Material3Config.fabClearance),
  );

  Widget buildHeader(List<StockedProduct> shown, {Widget? trailing}) {
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      currentCollection.type == CollectionType.shoppingList
          ? FeatureModuleIds.shoppingLists
          : FeatureModuleIds.inventory,
    );
    return CollectionHeader(
      collection: currentCollection,
      productCount: shown.length,
      startEditing: widget.startEditingTitle && writesOn,
      trailing: trailing,
      actionEdge: actionEdge,
      onRename: writesOn ? renameCollection : null,
      onDelete: deleting ? null : deleteCollection,
      onBack: hasBackButton(context)
          ? () => Navigator.of(context).maybePop()
          : null,
    );
  }

  /// Stock gestures for one inventory product row.
  Widget buildStockRow(
    BuildContext context,
    StockedProduct product,
    Widget card,
  ) {
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return card;
    }
    void select() => selection.select([product.id]);
    final stockActions = getIt.isRegistered<InventoryApi>()
        ? StockActions.inventory(
            getIt<InventoryApi>(),
            getIt<UserErrors>(),
            entries: inventoryEntries,
            receiptLines: getIt.isRegistered<IntakeReceiptLineTracker>()
                ? getIt<IntakeReceiptLineTracker>()
                : null,
          )
        : StockActions(getIt<ProductService>(), getIt<UserErrors>());
    return StockActionGestures(
      onSelect: select,
      actions: stockActions,
      product: product,
      onChanged: () {
        if (mounted) unawaited(reloadAndNotify());
      },
      child: card,
    );
  }
}
