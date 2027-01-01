import 'package:flutter/material.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/views/catalog_hub_view.dart';
import 'package:foodsavr/views/catalog_product_detail_view.dart';
import 'package:foodsavr/views/catalog_review_queue_view.dart';
import 'package:foodsavr/views/entry_detail_view.dart';
import 'package:foodsavr/views/personal_products_view.dart';
import 'package:foodsavr/views/product_detail_view.dart';
import 'package:foodsavr/widgets/product/estimated_expiry_indicator.dart';
import 'package:foodsavr/widgets/product/expiries_section.dart';
import 'package:foodsavr/widgets/product/product_detail_item.dart';
import 'package:foodsavr/widgets/product/product_details_card.dart';
import 'package:foodsavr/widgets/product/product_lookup_panel.dart';
import 'package:foodsavr/widgets/product/quantity_section.dart';
import 'package:foodsavr/widgets/product/stock_actions.dart';
import 'package:widgetbook/widgetbook.dart';

import '../fixtures/kitchen_fixtures.dart';
import '../fixtures/widgetbook_di.dart';
import '../frames/design_comparison_frame.dart';

/// Baseline `WIDGETS` catalog for Personal & Global Products (`design/WIDGETS.md §4`).
WidgetbookCategory buildProductsStories() {
  return WidgetbookCategory(
    name: 'Products',
    children: [
      WidgetbookComponent(
        name: 'ProductDetailView',
        useCases: [
          WidgetbookUseCase(
            name: 'Personal In-Stock (Milk)',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/product_detail_view.dart',
                  targetSubdir: 'products/personal/in-stock',
                  child: ProductDetailView(
                    product: KitchenFixtures.stockedMilk(),
                    onChanged: () {},
                  ),
                ),
              );
            },
          ),
          WidgetbookUseCase(
            name: 'Undated Pantry Item (Oats)',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/product_detail_view.dart',
                  targetSubdir: 'products/personal/readonly',
                  child: ProductDetailView(
                    product: KitchenFixtures.stockedOats(),
                    onChanged: () {},
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'EntryDetailView',
        useCases: [
          WidgetbookUseCase(
            name: 'Milk batch in Fridge',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/entry_detail_view.dart',
                  targetSubdir: 'products/personal/in-stock',
                  child: EntryDetailView(
                    ownerId: KitchenFixtures.userOwner,
                    entryId: KitchenFixtures.inventoryEntries().first.id,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'ProductDetailsCard',
        useCases: [
          WidgetbookUseCase(
            name: 'Stock Summary Card',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/product/product_details_card.dart',
                  targetSubdir: 'products/personal/in-stock',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: ProductDetailsCard(
                        product: KitchenFixtures.stockedMilk(),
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
        name: 'ExpiriesSection & StockActionButtons',
        useCases: [
          WidgetbookUseCase(
            name: 'Batches & Stock Controls',
            builder: (context) {
              ensureWidgetbookDependencies();
              final stockActions = StockActions.inventory(
                getIt<InventoryApi>(),
                getIt<UserErrors>(),
                entries: getIt<InventoryEntryApi>(),
              );
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/product/expiries_section.dart',
                  targetSubdir: 'products/personal/in-stock',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ExpiriesSection(
                            batches: KitchenFixtures.draftBatches(),
                            onAdd: () {},
                            onScan: () {},
                            onRemove: (_) {},
                          ),
                          const SizedBox(height: 16),
                          const Divider(),
                          const SizedBox(height: 16),
                          StockActionButtons(
                            actions: stockActions,
                            product: KitchenFixtures.stockedMilk(),
                            onChanged: (_) {},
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
        name: 'ProductLookupPanel',
        useCases: [
          WidgetbookUseCase(
            name: 'GTIN Lookup',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/product/product_lookup_panel.dart',
                  targetSubdir: 'products/catalog/linked',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: ProductLookupPanel(
                        initialQuery: KitchenFixtures.milkProduct.barcode,
                        catalog: getIt<CatalogApi>(),
                        authService: getIt<IAuthService>(),
                        onCandidate: (_) {},
                        onKeepBarcode: (_) {},
                        keepBarcodeLabel: 'Use barcode',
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
        name: 'CatalogHubView',
        useCases: [
          WidgetbookUseCase(
            name: 'Products directory',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/catalog_hub_view.dart',
                  targetSubdir: 'products/catalog-browse/products',
                  child: const CatalogHubView(),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'CatalogProductDetailView',
        useCases: [
          WidgetbookUseCase(
            name: 'Owned catalog product',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/catalog_product_detail_view.dart',
                  targetSubdir: 'products/catalog/linked',
                  child: CatalogProductDetailView(
                    entry: KitchenFixtures.globalCatalogEntries().first,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'CatalogReviewQueueView',
        useCases: [
          WidgetbookUseCase(
            name: 'Candidate Review Queue',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/catalog_review_queue_view.dart',
                  targetSubdir: 'products/catalog/not-owned',
                  child: CatalogReviewQueueView(
                    catalog: getIt<CatalogApi>(),
                    viewer: KitchenFixtures.userOwner,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'PersonalProductsView',
        useCases: [
          WidgetbookUseCase(
            name: 'Personal Products Tab (populated)',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: const PersonalProductsView(),
              );
            },
          ),
          WidgetbookUseCase(
            name: 'Personal Products Tab (empty)',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: true,
                child: const PersonalProductsView(),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'Product detail helpers',
        useCases: [
          WidgetbookUseCase(
            name: 'Quantity, expiry cue & detail row',
            builder: (context) {
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/product/quantity_section.dart',
                targetSubdir: 'products/personal/in-stock',
                child: Scaffold(
                  body: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      QuantitySection(quantity: 2, onChanged: (_) {}),
                      const ProductDetailItem(
                        icon: Icons.place_outlined,
                        label: 'Location',
                        value: 'Fridge',
                        valueTrailing: EstimatedExpiryIndicator(),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    ],
  );
}
