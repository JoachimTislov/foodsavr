import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../contracts/contracts.dart';
import '../constants/material3_config.dart';
import '../domains/inventory/api.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../service_locator.dart';
import '../services/camera_capability.dart';
import '../services/feature_module_registry.dart';
import '../services/owned_stock.dart';
import '../utils/product_add_helper.dart';
import '../utils/view_mode_helper.dart';
import '../widgets/collection/quick_import_shopping_dialog.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/inventory/list_query_controls.dart';
import '../widgets/inventory/list_sort_menu.dart';
import '../widgets/inventory/selectable_item.dart';
import '../widgets/product/add_product_quick_actions.dart';
import '../widgets/product/product_card_compact.dart';
import '../widgets/product/product_card_details.dart';
import '../widgets/product/product_card_normal.dart';
import '../widgets/product/view_mode_toggle.dart';
import 'collection_detail_base.dart';

/// The inventory detail screen: current stock, its expiry status and the
/// stock actions.
class InventoryDetailView extends CollectionDetailScaffold {
  const InventoryDetailView({
    super.key,
    required super.collection,
    super.onChanged,
    super.startEditingTitle,
  });

  @override
  State<InventoryDetailView> createState() => _InventoryDetailViewState();
}

class _InventoryDetailViewState
    extends CollectionDetailState<InventoryDetailView> {
  /// The owner's independent entries in this collection (#712): loaded from
  /// the inventory domain only when `OwnedStock` is not projecting them into
  /// the primary product list, so items are never double-rendered.
  List<InventoryEntry> domainEntries = const [];

  @override
  Future<void> afterContentsLoaded() async {
    // When OwnedStock is registered, CollectionDetailState already projects
    // this collection's inventory entries into `products`/`shown`.
    if (getIt.isRegistered<OwnedStock>()) {
      if (domainEntries.isNotEmpty && mounted) {
        setState(() => domainEntries = const []);
      }
      return;
    }
    final api = inventoryEntries;
    if (api == null) return;
    try {
      final entries = await api.listEntries(OwnerId(currentCollection.userId));
      if (!mounted) return;
      setState(() {
        domainEntries =
            [
              for (final entry in entries)
                if (entry.locationId == currentCollection.id) entry,
            ]..sort((a, b) {
              final byName = a.product.name.compareTo(b.product.name);
              return byName != 0 ? byName : a.id.value.compareTo(b.id.value);
            });
      });
    } on Object {
      // A read failure keeps the legacy view; the entries return next load.
      if (mounted) setState(() => domainEntries = const []);
    }
  }

  /// One entry's subtitle: its units and, when dated, when it expires.
  String _entrySubtitle(InventoryEntry entry) {
    final expiry = entry.expiryDate;
    final locale = context.locale.toString();
    return [
      'inventory.entries.quantity'.tr(
        namedArgs: {'quantity': '${entry.quantity}'},
      ),
      if (expiry != null) DateFormat.yMMMd(locale).format(expiry),
    ].join(' · ');
  }

  /// Confirms discarding one entry, with copy that spells out the entry-only
  /// effect: the registration and the same product's other entries remain
  /// (#712 ACs 1-3).
  Future<void> _confirmDiscard(InventoryEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('inventory.entries.discardTitle'.tr()),
        content: Text(
          'inventory.entries.discardMessage'.tr(
            namedArgs: {'name': entry.product.name},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('inventory.entries.discardConfirm'.tr()),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await changeInventoryEntry(entry, discard: true);
    }
  }

  @override
  Future<bool?> openAddProducts() async {
    final result = await getIt<ProductAddHelper>().startAddProductFlow(
      context,
      collectionId: currentCollection.id,
    );
    if (!mounted) return result;
    if (result == true) {
      await refreshCollectionAndProducts();
      if (mounted) widget.onChanged?.call(currentCollection);
    }
    return result;
  }

  @override
  Widget buildFab(BuildContext context) {
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return const SizedBox.shrink();
    }
    return AddProductQuickActions(
      productAdd: getIt<ProductAddHelper>(),
      quickImport: getIt<QuickImportShopping>(),
      camera: getIt<CameraCapability>(),
      collectionId: currentCollection.id,
      isShoppingList: false,
      onChanged: reloadAndNotify,
      child: FloatingActionButton(
        heroTag: 'collection_detail_fab_${currentCollection.id}',
        tooltip: 'product.add'.tr(),
        onPressed: openAddProducts,
        child: const Icon(Icons.add),
      ),
    );
  }

  @override
  Widget buildDetail(BuildContext context) {
    final expiryOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.expiryTracking,
    );
    final shown = (expiryOn ? query.query : query.query.withoutExpiryFilters())
        .apply(
          items,
          now: DateTime.now(),
          expiringSoonDays: collectionPreferences.expiringSoonDays,
        );
    final domainProductIds = {
      for (final entry in domainEntries) entry.product.productId.value,
    };
    final shownLegacy = domainProductIds.isEmpty
        ? shown
        : [
            for (final product in shown)
              if (!domainProductIds.contains(product.id)) product,
          ];
    final hasAnyRows = shownLegacy.isNotEmpty || domainEntries.isNotEmpty;
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (selection.isActive)
          PinnedHeaderSliver(child: buildSelectionBar(shownLegacy)),
        SliverContentConstraint(
          slivers: [
            SliverToBoxAdapter(
              child: buildHeader(
                shown,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Bound the sort label so it can ellipsize; otherwise a
                    // long locale + large text pushes the view-mode toggle
                    // out of hit-test range (#812 review).
                    Flexible(
                      child: ListSortMenu(
                        state: query,
                        showExpiry: expiryOn,
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: Material3Config.spacing8),
                    ViewModeToggle(
                      viewMode: query.viewMode,
                      onModeChanged: (mode) =>
                          query.update(() => query.viewMode = mode),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: ListQueryControls(
                state: query,
                products: items,
                showExpiryFilters: expiryOn,
              ),
            ),
            if (domainEntries.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'inventory.entries.title'.tr(),
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'inventory.entries.subtitle'.tr(),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      for (final entry in domainEntries)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(entry.product.name),
                          subtitle: Text(_entrySubtitle(entry)),
                          trailing:
                              FeatureModuleScope.isEnabled(
                                context,
                                FeatureModuleIds.inventory,
                              )
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip:
                                          'inventory.entries.consumeTooltip'
                                              .tr(),
                                      icon: const Icon(
                                        Icons.remove_circle_outline,
                                      ),
                                      onPressed:
                                          busyProductIds.contains(
                                            entry.id.value,
                                          )
                                          ? null
                                          : () => changeInventoryEntry(
                                              entry,
                                              discard: false,
                                            ),
                                    ),
                                    IconButton(
                                      tooltip:
                                          'inventory.entries.discardTooltip'
                                              .tr(),
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed:
                                          busyProductIds.contains(
                                            entry.id.value,
                                          )
                                          ? null
                                          : () => _confirmDiscard(entry),
                                    ),
                                  ],
                                )
                              : null,
                        ),
                    ],
                  ),
                ),
              ),
            if (shownLegacy.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 16),
                sliver: SliverList.builder(
                  itemCount: shownLegacy.length,
                  itemBuilder: (context, index) {
                    final product = shownLegacy[index];
                    void open() => navigateToProductDetail(product);
                    final card = switch (query.viewMode) {
                      ProductViewMode.compact => ProductCardCompact(
                        product: product,
                        onTap: open,
                      ),
                      ProductViewMode.normal => ProductCardNormal(
                        product: product,
                        onTap: open,
                      ),
                      ProductViewMode.details => ProductCardDetails(
                        product: product,
                        onTap: open,
                      ),
                    };
                    if (selection.isActive) {
                      return SelectableItem(
                        key: ValueKey(product.id),
                        label: product.name,
                        selected: selection.contains(product.id),
                        onToggle: () => selection.toggle(product.id),
                        child: card,
                      );
                    }
                    return buildStockRow(context, product, card);
                  },
                ),
              ),
            if (items.length <= 3 &&
                FeatureModuleScope.isEnabled(
                  context,
                  FeatureModuleIds.inventory,
                ) &&
                FeatureModuleScope.isEnabled(
                  context,
                  FeatureModuleIds.expiryTracking,
                ))
              SliverToBoxAdapter(
                child: TextButton(
                  onPressed: () async {
                    final changed = await getIt<ProductAddHelper>()
                        .startExpiryFirstFlow(
                          context,
                          collectionId: currentCollection.id,
                        );
                    if (mounted && changed == true) await reloadAndNotify();
                  },
                  child: Text('batchExpiry.registerOwned'.tr()),
                ),
              ),
            if (hasAnyRows) buildFabClearance(),
            if (!hasAnyRows)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyStateWidget(
                  icon: Icons.inventory_2_outlined,
                  title: items.isEmpty
                      ? 'collection.noProducts'.tr()
                      : 'listQuery.noMatches'.tr(),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
