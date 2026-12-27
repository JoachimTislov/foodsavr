import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/adaptive_layout.dart';
import '../../constants/material3_config.dart';
import '../../constants/product_categories.dart';
import '../../constants/stock_status.dart';
import '../../controllers/list_query_state.dart';
import '../../models/collection_model.dart';
import '../../models/stocked_product.dart';
import '../../utils/app_theme.dart';
import '../product/product_status_style.dart';
import 'list_sort_menu.dart';

class ListQueryControls extends StatelessWidget {
  const ListQueryControls({
    super.key,
    required this.state,
    required this.products,
    this.collections = const [],
    this.showExpiryFilters = true,
    this.showSort = true,
  });

  final ListQueryState state;
  final List<StockedProduct> products;
  final List<Collection> collections;
  final bool showExpiryFilters;
  final bool showSort;

  @override
  Widget build(BuildContext context) {
    final categories =
        products
            .map((product) => product.category)
            .whereType<String>()
            .where((category) => category.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final filterChips = <Widget>[
      if (showExpiryFilters)
        for (final status in ProductStatus.values)
          FilterChip(
            materialTapTargetSize: MaterialTapTargetSize.padded,
            label: Text(status.getMessage()),
            selected: state.status == status,
            onSelected: (selected) =>
                state.update(() => state.status = selected ? status : null),
          ),
      if (categories.isNotEmpty || state.category != null)
        PopupMenuButton<String>(
          onSelected: (value) =>
              state.update(() => state.category = value.isEmpty ? null : value),
          itemBuilder: (context) => [
            PopupMenuItem(value: '', child: Text('listQuery.anyCategory'.tr())),
            for (final category in categories)
              CheckedPopupMenuItem(
                value: category,
                checked: state.category == category,
                child: Text(ProductCategory.label(category)),
              ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Center(
              widthFactor: 1,
              child: Chip(
                materialTapTargetSize: MaterialTapTargetSize.padded,
                label: Text(
                  state.category == null
                      ? 'listQuery.category'.tr()
                      : ProductCategory.label(state.category!),
                ),
              ),
            ),
          ),
        ),
      if (collections.isNotEmpty || state.collectionId != null)
        PopupMenuButton<String>(
          onSelected: (value) => state.update(
            () => state.collectionId = value.isEmpty ? null : value,
          ),
          itemBuilder: (context) => [
            PopupMenuItem(
              value: '',
              child: Text('listQuery.anyCollection'.tr()),
            ),
            for (final collection in collections)
              CheckedPopupMenuItem(
                value: collection.id,
                checked: state.collectionId == collection.id,
                child: Text(collection.name),
              ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Center(
              widthFactor: 1,
              child: Chip(
                materialTapTargetSize: MaterialTapTargetSize.padded,
                label: Text(
                  collections
                          .where((item) => item.id == state.collectionId)
                          .firstOrNull
                          ?.name ??
                      'listQuery.collection'.tr(),
                ),
              ),
            ),
          ),
        ),
    ];
    final sortMenu = showSort
        ? ListSortMenu(state: state, showExpiry: showExpiryFilters)
        : null;
    final hasControlsRow = filterChips.isNotEmpty || sortMenu != null;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Material3Config.spacing16,
        vertical: Material3Config.spacing8,
      ),
      // Filter chips and sort always sit above the search field (A11).
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasControlsRow) ...[
            LayoutBuilder(
              builder: (context, constraints) {
                final wide =
                    constraints.maxWidth >= AdaptiveLayout.mediumBreakpoint;
                if (wide && sortMenu != null && filterChips.isNotEmpty) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: Material3Config.spacing8,
                          runSpacing: Material3Config.spacing8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: filterChips,
                        ),
                      ),
                      const SizedBox(width: Material3Config.spacing8),
                      sortMenu,
                    ],
                  );
                }
                return Wrap(
                  spacing: Material3Config.spacing8,
                  runSpacing: Material3Config.spacing8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [...filterChips, ?sortMenu],
                );
              },
            ),
            const SizedBox(height: Material3Config.spacing12),
          ],
          TextFormField(
            initialValue: state.search,
            onChanged: state.searchFor,
            decoration: InputDecoration(
              labelText: 'listQuery.search'.tr(),
              prefixIcon: const Icon(Icons.search),
              constraints: const BoxConstraints(minHeight: AppSizes.input),
            ),
          ),
        ],
      ),
    );
  }
}
