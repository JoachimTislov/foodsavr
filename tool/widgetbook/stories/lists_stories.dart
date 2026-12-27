import 'package:flutter/material.dart';
import 'package:foodsavr/controllers/list_query_state.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/view_mode_helper.dart';
import 'package:foodsavr/views/collection_list_view.dart';
import 'package:foodsavr/views/inventory_detail_view.dart';
import 'package:foodsavr/widgets/activity/activity_tile.dart';
import 'package:foodsavr/widgets/collection/add_text_item_field.dart';
import 'package:foodsavr/widgets/collection/collection_card.dart';
import 'package:foodsavr/widgets/collection/shopping_list_item_card.dart';
import 'package:foodsavr/widgets/common/adaptive_sheet.dart';
import 'package:foodsavr/widgets/common/empty_state_widget.dart';
import 'package:foodsavr/widgets/common/inline_submit_field.dart';
import 'package:foodsavr/widgets/common/search_field.dart';
import 'package:foodsavr/widgets/inventory/list_query_controls.dart';
import 'package:foodsavr/widgets/inventory/list_sort_menu.dart';
import 'package:foodsavr/widgets/product/product_card_compact.dart';
import 'package:foodsavr/widgets/product/product_card_details.dart';
import 'package:foodsavr/widgets/product/product_card_normal.dart';
import 'package:foodsavr/widgets/product/product_list_item.dart';
import 'package:foodsavr/widgets/product/view_mode_toggle.dart';
import 'package:widgetbook/widgetbook.dart';

import '../fixtures/kitchen_fixtures.dart';
import '../fixtures/widgetbook_di.dart';
import '../frames/design_comparison_frame.dart';

/// Baseline `WIDGETS` catalog for Lists, Search & Mode Projections (`design/WIDGETS.md §3`).
WidgetbookCategory buildListsStories() {
  return WidgetbookCategory(
    name: 'Lists',
    children: [
      WidgetbookComponent(
        name: 'ProductListItem & Cards',
        useCases: [
          WidgetbookUseCase(
            name: 'Inventory Row Variants',
            builder: (context) {
              ensureWidgetbookDependencies();
              final products = KitchenFixtures.stockedProducts();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/product/product_list_item.dart',
                  targetSubdir: 'modes/inventory',
                  child: Scaffold(
                    body: ListView(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      children: [
                        ProductListItem(product: KitchenFixtures.milkProduct),
                        const SizedBox(height: 8),
                        for (final stocked in products.take(4))
                          ProductCardCompact(product: stocked, onTap: () {}),
                        const SizedBox(height: 8),
                        ProductCardNormal(
                          product: products.first,
                          onTap: () {},
                        ),
                        ProductCardDetails(
                          product: KitchenFixtures.stockedOats(),
                          onTap: () {},
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: ViewModeToggle(
                            viewMode: ProductViewMode.compact,
                            onModeChanged: (_) {},
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'ShoppingListItemCard',
        useCases: [
          WidgetbookUseCase(
            name: 'To-Buy Row',
            builder: (context) {
              ensureWidgetbookDependencies();
              final items = KitchenFixtures.shoppingItems();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath:
                      'lib/widgets/collection/shopping_list_item_card.dart',
                  targetSubdir: 'shopping/suggestions/suggested',
                  child: Scaffold(
                    body: ListView(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      children: [
                        for (var i = 0; i < items.length; i++)
                          ShoppingListItemCard(
                            product: items[i],
                            bought: i == items.length - 1,
                            onBoughtChanged: (_) {},
                            onIncrease: () {},
                            onDecrease: () {},
                            onTap: () {},
                            onEdit: () async {},
                            onMove: () async {},
                            onDuplicate: () async {},
                            onDelete: () async {},
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'ListQueryControls & SearchField',
        useCases: [
          WidgetbookUseCase(
            name: 'Query Controls & Search',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/inventory/list_query_controls.dart',
                  targetSubdir: 'modes/expiry',
                  child: const _ListQueryPreview(),
                ),
              );
            },
          ),
          WidgetbookUseCase(
            name: 'Sort Menu',
            builder: (context) {
              return const DesignComparisonFrame(
                widgetPath: 'lib/widgets/inventory/list_sort_menu.dart',
                targetSubdir: 'modes/expiry',
                child: _ListSortMenuPreview(),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'ActivityTile',
        useCases: [
          WidgetbookUseCase(
            name: 'Legacy & Domain Feed Rows',
            builder: (context) {
              final legacyEntries = KitchenFixtures.activityEntries();
              final domainEntries = KitchenFixtures.domainActivityEntries();
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/activity/activity_tile.dart',
                targetSubdir: 'modes/activity',
                child: Scaffold(
                  body: ListView(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    children: [
                      for (final entry in legacyEntries)
                        ActivityTile(entry: entry, onRevert: () {}),
                      const Divider(),
                      for (final entry in domainEntries)
                        DomainActivityTile(
                          entry: entry,
                          reverted: false,
                          onRevert: () {},
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'AdaptiveSheet',
        useCases: [
          WidgetbookUseCase(
            name: 'Modal Launcher',
            builder: (context) {
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/common/adaptive_sheet.dart',
                targetSubdir: 'settings/mode-switcher/add-custom',
                child: Scaffold(
                  body: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Bottom sheet on compact · Centered dialog (${AdaptiveSheet.dialogWidth.toInt()}px) on medium/expanded',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            icon: const Icon(Icons.open_in_new),
                            label: const Text('Open AdaptiveSheet'),
                            onPressed: () {
                              AdaptiveSheet.show<void>(
                                context,
                                builder: (sheetContext) => Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      'AdaptiveSheet Preview',
                                      style: Theme.of(
                                        sheetContext,
                                      ).textTheme.titleLarge,
                                    ),
                                    const SizedBox(height: 8),
                                    const Text(
                                      'Renders inside showModalBottomSheet on Compact and Dialog on Medium/Expanded.',
                                    ),
                                    const SizedBox(height: 16),
                                    FilledButton(
                                      onPressed: () =>
                                          Navigator.of(sheetContext).pop(),
                                      child: const Text('Close'),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'CollectionListView',
        useCases: [
          WidgetbookUseCase(
            name: 'Inventories',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/collection_list_view.dart',
                  targetSubdir: 'modes/inventory',
                  child: const CollectionListView(
                    typeFilter: CollectionType.inventory,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'InventoryDetailView',
        useCases: [
          WidgetbookUseCase(
            name: 'Fridge stock',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/inventory_detail_view.dart',
                  targetSubdir: 'modes/inventory',
                  child: InventoryDetailView(
                    collection: KitchenFixtures.fridgeCollection,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'List supporting widgets',
        useCases: [
          WidgetbookUseCase(
            name: 'Cards, empty state & add field',
            builder: (context) {
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/collection/collection_card.dart',
                targetSubdir: 'modes/inventory',
                child: const _ListSupportingPreview(),
              );
            },
          ),
        ],
      ),
    ],
  );
}

class _ListSupportingPreview extends StatefulWidget {
  const _ListSupportingPreview();

  @override
  State<_ListSupportingPreview> createState() => _ListSupportingPreviewState();
}

class _ListSupportingPreviewState extends State<_ListSupportingPreview> {
  final _inlineController = TextEditingController();

  @override
  void dispose() {
    _inlineController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          CollectionCard(
            collection: KitchenFixtures.fridgeCollection,
            productCount: KitchenFixtures.fridgeCollection.itemCount,
            onTap: () {},
          ),
          const EmptyStateWidget(
            icon: Icons.inventory_2_outlined,
            title: 'No products yet',
            subtitle: 'Add one product or scan a receipt.',
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: AddTextItemField(onAdd: (_) async => true),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: InlineSubmitField(
              controller: _inlineController,
              onSubmit: () {},
              tooltip: 'Add',
              icon: Icons.add,
              decoration: const InputDecoration(hintText: 'Add an item'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ListQueryPreview extends StatefulWidget {
  const _ListQueryPreview();

  @override
  State<_ListQueryPreview> createState() => _ListQueryPreviewState();
}

class _ListQueryPreviewState extends State<_ListQueryPreview> {
  final _queryState = ListQueryState('widgetbook');
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _queryState.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final products = KitchenFixtures.stockedProducts();
    return Scaffold(
      body: ListenableBuilder(
        listenable: _queryState,
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListQueryControls(
                state: _queryState,
                products: products,
                collections: KitchenFixtures.collections,
              ),
              const Divider(),
              SearchField(controller: _searchController, onChanged: (_) {}),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListSortMenuPreview extends StatefulWidget {
  const _ListSortMenuPreview();

  @override
  State<_ListSortMenuPreview> createState() => _ListSortMenuPreviewState();
}

class _ListSortMenuPreviewState extends State<_ListSortMenuPreview> {
  final _queryState = ListQueryState('widgetbook_sort');

  @override
  void dispose() {
    _queryState.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(child: ListSortMenu(state: _queryState)),
    );
  }
}
