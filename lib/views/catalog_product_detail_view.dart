import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/adaptive_layout.dart';
import '../contracts/ids.dart';
import '../contracts/product_snapshot.dart';
import '../domains/catalog/api.dart';
import '../domains/shopping_lists/api.dart';
import '../interfaces/i_auth_service.dart';
import '../models/stocked_product.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../routes/page_trail.dart';
import '../service_locator.dart';
import '../services/collection_service.dart';
import '../services/feature_module_registry.dart';
import '../services/owned_stock.dart';
import '../utils/collection_types.dart';
import '../utils/user_error.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/product/catalog_facts_list.dart';
import '../widgets/product/household_stock_bridge.dart';
import 'product_detail_view.dart';
import 'product_form_view.dart';

/// Read-only shared catalog product with household stock actions (C9).
class CatalogProductDetailView extends StatefulWidget {
  const CatalogProductDetailView({
    super.key,
    this.entry,
    this.entryId,
    this.catalog,
  });

  final CatalogEntry? entry;
  final String? entryId;
  final CatalogApi? catalog;

  @override
  State<CatalogProductDetailView> createState() =>
      _CatalogProductDetailViewState();
}

class _CatalogProductDetailViewState extends State<CatalogProductDetailView> {
  late final CatalogApi _catalog = widget.catalog ?? getIt<CatalogApi>();
  CatalogEntry? _entry;
  StockedProduct? _owned;
  String? _location;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      var entry = widget.entry;
      if (entry == null) {
        final id = widget.entryId;
        final all = await _catalog.listGlobal();
        entry = all
            .where((item) => item.id == id || item.barcode == id)
            .firstOrNull;
      }
      final owned = entry == null ? null : await _ownedStock(entry);
      if (!mounted) return;
      setState(() {
        _entry = entry;
        _owned = owned?.$1;
        _location = owned?.$2;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<(StockedProduct, String?)?> _ownedStock(CatalogEntry entry) async {
    final userId = getIt.isRegistered<IAuthService>()
        ? getIt<IAuthService>().getUserId()
        : null;
    if (userId == null || !getIt.isRegistered<OwnedStock>()) return null;
    final rows = await getIt<OwnedStock>().list(userId, forceRefresh: true);
    final match = rows.where((row) {
      return row.id == entry.id ||
          row.mappedFromProductId == entry.id ||
          (entry.barcode != null && row.barcode == entry.barcode);
    }).firstOrNull;
    if (match == null) return null;
    String? location;
    if (getIt.isRegistered<CollectionService>()) {
      final inventories = await getIt<CollectionService>()
          .getInventoriesByProductId(userId, match.id);
      location = inventories.map((c) => c.name).join(', ');
      if (location.isEmpty) location = null;
    }
    return (match, location);
  }

  ProductSnapshot _snapshot(CatalogEntry entry) => ProductSnapshot(
    productId: ProductId(entry.id),
    name: entry.name,
    barcode: entry.barcode,
    category: entry.category,
    unit: entry.unit,
  );

  Future<void> _addToInventory() async {
    final entry = _entry;
    if (entry == null) return;
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return;
    }
    final saved = await ProductFormView.show(context, candidate: entry);
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('catalog.product.addedInventory'.tr())),
      );
      await _reload();
    }
  }

  Future<void> _addToShopping() async {
    final entry = _entry;
    if (entry == null) return;
    if (!FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.shoppingLists,
    )) {
      return;
    }
    final userId = getIt<IAuthService>().getUserId();
    if (userId == null) return;
    try {
      final lists = await getIt<CollectionService>().getCollectionsForUser(
        userId,
        type: CollectionType.shoppingList,
      );
      if (lists.isEmpty) {
        throw StateError('No shopping list');
      }
      if (!getIt.isRegistered<ShoppingListsApi>()) {
        throw StateError('Shopping lists unavailable');
      }
      await getIt<ShoppingListsApi>().addEntry(
        OwnerId(userId),
        listId: lists.first.id,
        product: _snapshot(entry),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('catalog.product.addedShopping'.tr())),
      );
    } catch (error, stack) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            getIt<UserErrors>().message(
              error,
              'catalog.product.missing'.tr(),
              stack,
            ),
          ),
        ),
      );
    }
  }

  Future<void> _openPersonal() async {
    final owned = _owned;
    if (owned == null) return;
    await PageTrail.push<void>(
      context,
      label: owned.name,
      builder: (_) => ProductDetailView(product: owned),
    );
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = _entry;
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.inventory,
    );
    final shoppingOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.shoppingLists,
    );
    return Scaffold(
      body: ContentConstraint(
        maxWidth: AdaptiveLayout.detailMaxWidth,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : entry == null || _error != null
            ? EmptyStateWidget(
                icon: Icons.public_off,
                title: 'catalog.product.missing'.tr(),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                children: [
                  Text(
                    entry.name,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    entry.brand == null || entry.brand!.isEmpty
                        ? 'catalog.product.subtitleNoBrand'.tr(
                            namedArgs: {'gtin': entry.barcode ?? entry.id},
                          )
                        : 'catalog.product.subtitle'.tr(
                            namedArgs: {
                              'gtin': entry.barcode ?? entry.id,
                              'brand': entry.brand!,
                            },
                          ),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (shoppingOn)
                        OutlinedButton.icon(
                          onPressed: _addToShopping,
                          icon: const Icon(Icons.add_shopping_cart),
                          label: Text('catalog.product.shoppingList'.tr()),
                        ),
                      if (writesOn)
                        FilledButton.icon(
                          onPressed: _addToInventory,
                          icon: const Icon(Icons.add),
                          label: Text('catalog.product.addInventory'.tr()),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  HouseholdStockBridge(
                    quantity: _owned?.quantity ?? 0,
                    location: _location,
                    onOpenPersonal: _owned == null ? null : _openPersonal,
                  ),
                  const SizedBox(height: 24),
                  CatalogFactsList(entry: entry),
                  const SizedBox(height: 24),
                  Text(
                    'catalog.product.sharedNoteTitle'.tr(),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'catalog.product.sharedNote'.tr(),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
