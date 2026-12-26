import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../controllers/list_query_state.dart';
import '../../models/collection_model.dart';
import '../../models/stocked_product.dart';
import '../product/product_status_style.dart';
import '../../constants/product_categories.dart';
import '../../constants/stock_status.dart';

class ListQueryControls extends StatelessWidget {
  const ListQueryControls({
    super.key,
    required this.state,
    required this.products,
    this.collections = const [],
    this.showExpiryFilters = true,
  });

  final ListQueryState state;
  final List<StockedProduct> products;
  final List<Collection> collections;
  final bool showExpiryFilters;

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
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      // Chips first, then the search field: the filters always sit above it.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (showExpiryFilters)
                for (final status in ProductStatus.values)
                  FilterChip(
                    label: Text(status.getMessage()),
                    selected: state.status == status,
                    onSelected: (selected) => state.update(
                      () => state.status = selected ? status : null,
                    ),
                  ),
              if (categories.isNotEmpty || state.category != null)
                PopupMenuButton<String>(
                  onSelected: (value) => state.update(
                    () => state.category = value.isEmpty ? null : value,
                  ),
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: '',
                      child: Text('listQuery.anyCategory'.tr()),
                    ),
                    for (final category in categories)
                      CheckedPopupMenuItem(
                        value: category,
                        checked: state.category == category,
                        child: Text(ProductCategory.label(category)),
                      ),
                  ],
                  child: Chip(
                    label: Text(
                      state.category == null
                          ? 'listQuery.category'.tr()
                          : ProductCategory.label(state.category!),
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
                  child: Chip(
                    label: Text(
                      collections
                              .where((item) => item.id == state.collectionId)
                              .firstOrNull
                              ?.name ??
                          'listQuery.collection'.tr(),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextFormField(
            initialValue: state.search,
            onChanged: state.searchFor,
            decoration: InputDecoration(
              labelText: 'listQuery.search'.tr(),
              prefixIcon: const Icon(Icons.search),
            ),
          ),
        ],
      ),
    );
  }
}
