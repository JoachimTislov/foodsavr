import 'package:flutter/material.dart';

import '../models/collection_model.dart';
import '../utils/collection_types.dart';
import 'inventory_detail_view.dart';
import 'shopping_list_detail_view.dart';

/// Opens the detail screen of [collection]: the inventory detail for stock,
/// the shopping-list detail for a list to buy.
///
/// The two screens share their loading and selection state in
/// [CollectionDetailScaffold] but keep their own UI and actions, so neither
/// domain's flow grows inside the other.
class CollectionDetailView extends StatelessWidget {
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
  Widget build(BuildContext context) =>
      collection.type == CollectionType.shoppingList
      ? ShoppingListDetailView(
          collection: collection,
          onChanged: onChanged,
          startEditingTitle: startEditingTitle,
        )
      : InventoryDetailView(
          collection: collection,
          onChanged: onChanged,
          startEditingTitle: startEditingTitle,
        );
}
