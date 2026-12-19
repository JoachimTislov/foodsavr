import 'package:flutter/material.dart';

import '../models/collection_model.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../services/feature_module_registry.dart';
import '../utils/collection_types.dart';
import 'inventory_detail_view.dart';
import 'shopping_list_detail_view.dart';

/// Opens the detail screen of [collection]: the inventory detail for stock,
/// the shopping-list detail for a list to buy.
///
/// The two screens share their loading and selection state in
/// [CollectionDetailScaffold] but keep their own UI and actions, so neither
/// domain's flow grows inside the other.
class CollectionDetailView extends StatefulWidget {
  final Collection collection;

  /// When set, the view is embedded beside a list: it has no back button and
  /// reports an edited collection, or null once it was deleted.
  final ValueChanged<Collection?>? onChanged;

  /// Opens with the title in edit mode, for a collection just created.
  final bool startEditingTitle;

  const CollectionDetailView({
    super.key,
    required this.collection,
    this.onChanged,
    this.startEditingTitle = false,
  });

  @override
  State<CollectionDetailView> createState() => _CollectionDetailViewState();
}

class _CollectionDetailViewState extends State<CollectionDetailView> {
  bool _closingForModule = false;

  bool get _shoppingListOff =>
      widget.collection.type == CollectionType.shoppingList &&
      !FeatureModuleScope.isEnabled(context, FeatureModuleIds.shoppingLists);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_closingForModule || !_shoppingListOff || widget.onChanged != null) {
      return;
    }
    _closingForModule = true;
    scheduleModuleOffPop(context);
  }

  @override
  Widget build(BuildContext context) {
    if (_shoppingListOff) return const SizedBox.shrink();
    return widget.collection.type == CollectionType.shoppingList
        ? ShoppingListDetailView(
            collection: widget.collection,
            onChanged: widget.onChanged,
            startEditingTitle: widget.startEditingTitle,
          )
        : InventoryDetailView(
            collection: widget.collection,
            onChanged: widget.onChanged,
            startEditingTitle: widget.startEditingTitle,
          );
  }
}
