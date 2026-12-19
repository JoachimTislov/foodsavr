import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../models/collection_model.dart';
import '../../platform/feature_modules/feature_module_scope.dart';
import '../../services/feature_module_registry.dart';
import '../../utils/collection_types.dart';
import '../../utils/product_add_helper.dart';
import '../../views/add_product_to_collection_view.dart';
import '../common/quick_actions.dart';
import 'quick_import_shopping_dialog.dart';

/// Quick actions for a collection widget: open it, or add to it without
/// opening it.
class CollectionQuickActions extends StatelessWidget {
  final Collection collection;
  final ProductAddHelper productAdd;
  final QuickImportShopping quickImport;

  /// The widget's tap.
  final VoidCallback onOpen;

  /// Reloads after something was added.
  final Future<void> Function() onChanged;

  final Widget child;

  const CollectionQuickActions({
    super.key,
    required this.collection,
    required this.productAdd,
    required this.quickImport,
    required this.onOpen,
    required this.onChanged,
    required this.child,
  });

  Future<void> _run(Future<bool?> Function() action) async {
    if (await action() == true) await onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final isShoppingList = collection.type == CollectionType.shoppingList;
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      isShoppingList
          ? FeatureModuleIds.shoppingLists
          : FeatureModuleIds.inventory,
    );
    return QuickActions(
      actions: [
        QuickAction(
          label: 'quickActions.open'.tr(),
          icon: Icons.open_in_new,
          onSelected: onOpen,
        ),
        if (writesOn)
          QuickAction(
            label: 'product.add'.tr(),
            icon: Icons.add,
            onSelected: () => unawaited(
              _run(
                () => isShoppingList
                    ? AddProductToCollectionView.show(context, collection.id)
                    : productAdd.startAddProductFlow(
                        context,
                        collectionId: collection.id,
                      ),
              ),
            ),
          ),
        if (isShoppingList)
          QuickAction(
            label: 'quickActions.import'.tr(),
            icon: Icons.playlist_add,
            onSelected: () => unawaited(
              _run(
                () => quickImport.show(context, collectionId: collection.id),
              ),
            ),
          ),
      ],
      child: child,
    );
  }
}
