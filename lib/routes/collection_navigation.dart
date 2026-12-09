import 'package:flutter/foundation.dart';

import '../models/collection_model.dart';
import '../utils/collection_types.dart';

/// A collection waiting to be shown by the tab of its type.
class CollectionOpenRequest {
  final Collection collection;
  final bool startEditingTitle;

  const CollectionOpenRequest(
    this.collection, {
    this.startEditingTitle = false,
  });
}

/// Opens collections in the tab of their type, so the navigation shows where
/// the user is. The composition shell applies the request
/// (lib/app/route_intents.dart): within the collection's tab, or outside the
/// app shell, it pushes the page; otherwise it switches the branch and hands
/// the request to it.
class CollectionNavigation {
  const CollectionNavigation._();

  /// The request each tab takes when it is shown.
  static final Map<CollectionType, ValueNotifier<CollectionOpenRequest?>>
  requests = {
    for (final type in CollectionType.values) type: ValueNotifier(null),
  };

  static int branchOf(CollectionType type) => switch (type) {
    CollectionType.inventory => 1,
    CollectionType.shoppingList => 2,
  };
}
