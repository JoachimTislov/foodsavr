import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../platform/feature_modules/feature_module_scope.dart';
import '../service_locator.dart';
import '../services/camera_capability.dart';
import '../services/feature_module_registry.dart';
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
  Widget buildFab(BuildContext context) => AddProductQuickActions(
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

  @override
  Widget buildDetail(BuildContext context) {
    final shown = query.query.apply(
      items,
      now: DateTime.now(),
      expiringSoonDays: collectionPreferences.expiringSoonDays,
    );
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (selection.isActive)
          PinnedHeaderSliver(child: buildSelectionBar(shown)),
        SliverContentConstraint(
          slivers: [
            SliverToBoxAdapter(
              child: buildHeader(
                shown,
                trailing: ListSortMenu(
                  state: query,
                  showExpiry: true,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Align(
                alignment: Alignment.centerRight,
                child: ViewModeToggle(
                  viewMode: query.viewMode,
                  onModeChanged: (mode) =>
                      query.update(() => query.viewMode = mode),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: ListQueryControls(
                state: query,
                products: items,
                showExpiryFilters: true,
              ),
            ),
            if (shown.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 16),
                sliver: SliverList.builder(
                  itemCount: shown.length,
                  itemBuilder: (context, index) {
                    final product = shown[index];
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
            if (currentCollection.productIds.length <= 3 &&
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
            if (shown.isNotEmpty) buildFabClearance(),
            if (shown.isEmpty)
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
