import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../platform/feature_modules/feature_module_scope.dart';
import '../../services/feature_module_registry.dart';
import '../../utils/collection_create_flow.dart';
import '../../utils/collection_types.dart';
import '../../utils/product_add_helper.dart';
import '../common/kickstart_card.dart';
import 'create_collection_button.dart';

/// The empty state for a user without any collection of [type].
class CollectionKickstartCard extends StatelessWidget {
  final CollectionType type;

  /// Reloads the owner after an action that changed the user's data.
  final Future<void> Function() onChanged;

  /// Fills the available width instead of stopping at the card's maximum.
  final bool fillWidth;
  final bool offerRegistration;

  final ProductAddHelper productAdd;
  final CollectionCreateFlow createFlow;

  const CollectionKickstartCard({
    super.key,
    required this.type,
    required this.onChanged,
    required this.productAdd,
    required this.createFlow,
    this.fillWidth = false,
    this.offerRegistration = true,
  });

  @override
  Widget build(BuildContext context) {
    final isShoppingList = type == CollectionType.shoppingList;
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      isShoppingList
          ? FeatureModuleIds.shoppingLists
          : FeatureModuleIds.inventory,
    );
    return KickstartCard(
      width: fillWidth ? double.infinity : KickstartCard.maxWidth,
      icon: isShoppingList
          ? Icons.shopping_cart_outlined
          : Icons.inventory_2_outlined,
      title: isShoppingList
          ? 'kickstart.shoppingList.title'.tr()
          : 'kickstart.inventory.title'.tr(),
      message: isShoppingList
          ? 'kickstart.shoppingList.message'.tr()
          : 'kickstart.inventory.message'.tr(),
      actions: [
        if (writesOn)
          CreateCollectionButton(
            type: type,
            onCreated: onChanged,
            createFlow: createFlow,
          ),
      ],
      secondaryActions: [
        if (!isShoppingList) ...[
          if (offerRegistration &&
              FeatureModuleScope.isEnabled(
                context,
                FeatureModuleIds.expiryTracking,
              ))
            TextButton(
              onPressed: () async {
                if (await productAdd.startExpiryFirstFlow(context) == true) {
                  await onChanged();
                }
              },
              child: Text('batchExpiry.registerOwned'.tr()),
            ),
          if (FeatureModuleScope.isEnabled(
            context,
            FeatureModuleIds.sharedCatalog,
          ))
            TextButton.icon(
              onPressed: () => context.go('/dashboard/registry'),
              icon: const Icon(Icons.public_outlined),
              label: Text('kickstart.browseProducts'.tr()),
            ),
          if (writesOn)
            TextButton.icon(
              onPressed: () async {
                final added = await productAdd.startAddProductFlow(context);
                if (added == true) await onChanged();
              },
              icon: const Icon(Icons.qr_code_scanner),
              label: Text('product.scanBarcode'.tr()),
            ),
        ],
      ],
    );
  }
}
