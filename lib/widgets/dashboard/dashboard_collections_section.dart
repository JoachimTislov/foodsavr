import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../app/route_intents.dart';
import '../../contracts/contracts.dart';
import '../../constants/adaptive_layout.dart';
import '../../constants/material3_config.dart';
import '../../models/action_edge.dart';
import '../../models/collection_model.dart';
import '../../platform/feature_modules/feature_module_scope.dart';
import '../../services/feature_module_registry.dart';
import '../../utils/collection_types.dart';
import '../../utils/collection_create_flow.dart';
import '../../utils/product_add_helper.dart';
import '../collection/collection_card.dart';
import '../collection/collection_kickstart_card.dart';
import '../collection/collection_quick_actions.dart';
import '../collection/quick_import_shopping_dialog.dart';
import '../common/action_dock.dart';

/// The user's inventories or shopping lists as a dashboard section, with the
/// kickstart for creating the first one.
class DashboardCollectionsSection extends StatelessWidget {
  final CollectionType type;
  final List<Collection> collections;

  /// Product count per collection ID, where known.
  final Map<String, int> productCounts;

  /// Reloads the dashboard after a collection changed.
  final Future<void> Function() onChanged;

  final CollectionCreateFlow createFlow;
  final ProductAddHelper productAdd;
  final QuickImportShopping quickImport;

  /// Opens a collection's detail from the composition shell.
  final IntentRoutes routes;
  final bool offerRegistration;

  /// Which edge the header actions dock to. Trailing unless the user prefers
  /// leading.
  final ActionEdge actionEdge;

  /// Optional item-name preview under a shopping list card.
  final String? preview;

  /// Suggested shopping count when auto shopping is on.
  final int suggestedCount;

  const DashboardCollectionsSection({
    super.key,
    required this.createFlow,
    required this.productAdd,
    required this.quickImport,
    required this.routes,
    required this.type,
    required this.collections,
    required this.productCounts,
    required this.onChanged,
    this.offerRegistration = true,
    this.actionEdge = ActionEdge.trailing,
    this.preview,
    this.suggestedCount = 0,
  });

  Future<void> _create(BuildContext context) async {
    final created = await createFlow.run(context, type);
    if (created != null) await onChanged();
  }

  Future<void> _addProduct(BuildContext context) async {
    if (await productAdd.startAddProductFlow(context) == true) {
      await onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isShoppingList = type == CollectionType.shoppingList;
    // Large screens keep Add Product with the inventory. Compact keeps the
    // quick-action placement and this header's icon-only create.
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      isShoppingList
          ? FeatureModuleIds.shoppingLists
          : FeatureModuleIds.inventory,
    );
    final contentAdd =
        !isShoppingList && WindowSize.of(context).isExpanded && writesOn;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ActionDock(
          edge: actionEdge,
          content: Semantics(
            header: true,
            child: Text(
              isShoppingList
                  ? 'dashboard.shoppingList'.tr()
                  : 'dashboard.myInventory'.tr(),
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          actions: [
            if (contentAdd)
              TextButton.icon(
                onPressed: () => _addProduct(context),
                icon: const Icon(Icons.add),
                label: Text(
                  'dashboard.createProduct'.tr(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            // The kickstart offers the first one.
            if (collections.isNotEmpty && writesOn)
              ValueListenableBuilder<bool>(
                valueListenable: createFlow.guard.busy,
                builder: (context, busy, _) => IconButton(
                  icon: busy
                      ? const SizedBox.square(
                          dimension: 18, // Material button icon size.
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add),
                  tooltip: isShoppingList
                      ? 'collection.add_shopping_list'.tr()
                      : 'collection.add_inventory'.tr(),
                  onPressed: busy ? null : () => _create(context),
                ),
              ),
          ],
        ),
        const SizedBox(height: Material3Config.spacing8),
        if (isShoppingList && suggestedCount > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: Material3Config.spacing8),
            child: Text(
              'dashboard.suggestedCount'.tr(
                namedArgs: {'count': '$suggestedCount'},
              ),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        if (collections.isEmpty)
          CollectionKickstartCard(
            type: type,
            onChanged: onChanged,
            productAdd: productAdd,
            createFlow: createFlow,
            fillWidth: true,
            offerRegistration: offerRegistration,
          )
        else
          for (final collection in collections) ...[
            CollectionQuickActions(
              key: ValueKey(collection.id),
              collection: collection,
              productAdd: productAdd,
              quickImport: quickImport,
              onOpen: () =>
                  routes.open<void>(context, CollectionIntent(collection.id)),
              onChanged: onChanged,
              child: CollectionCard(
                collection: collection,
                productCount:
                    productCounts[collection.id] ?? collection.itemCount,
                margin: const EdgeInsets.only(bottom: Material3Config.spacing8),
                // The dashboard reloads itself once it is shown again.
                onTap: () =>
                    routes.open<void>(context, CollectionIntent(collection.id)),
              ),
            ),
            if (isShoppingList &&
                (preview ?? _shoppingPreview(collection)).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(
                  left: Material3Config.spacing8,
                  bottom: Material3Config.spacing8,
                ),
                child: Text(
                  preview ?? _shoppingPreview(collection),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
      ],
    );
  }
}

String _shoppingPreview(Collection collection) {
  final names = [
    for (final item in collection.textItems.values)
      if (item.name.trim().isNotEmpty) item.name.trim(),
  ];
  return names.take(3).join(' · ');
}
