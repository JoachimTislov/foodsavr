import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/collection_model.dart';
import '../utils/collection_types.dart';
import '../views/collection_detail_view.dart';
import 'page_trail.dart';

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
/// the user is.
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

  /// Switches to the tab of [collection] and opens it there. Within that tab,
  /// or outside the app shell, it pushes the page and completes once it closed.
  static Future<void> open(
    BuildContext context,
    Collection collection, {
    bool startEditingTitle = false,
  }) async {
    final shell = StatefulNavigationShell.maybeOf(context);
    final branch = branchOf(collection.type);
    if (shell == null || shell.widget.currentIndex == branch) {
      await PageTrail.push<void>(
        context,
        label: collection.name,
        builder: (_) => CollectionDetailView(
          collection: collection,
          startEditingTitle: startEditingTitle,
        ),
      );
      return;
    }
    requests[collection.type]!.value = CollectionOpenRequest(
      collection,
      startEditingTitle: startEditingTitle,
    );
    PageTrail.branches[branch].popTo(null);
    shell.goBranch(branch, initialLocation: true);
  }
}
