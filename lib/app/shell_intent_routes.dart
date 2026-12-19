import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/contracts/contracts.dart';
import 'package:go_router/go_router.dart';
import 'package:injectable/injectable.dart';

import '../injection.dart';
import '../models/stocked_product.dart';
import '../services/owned_stock.dart';
import '../interfaces/i_auth_service.dart';
import '../routes/collection_navigation.dart';
import '../routes/page_trail.dart';
import '../services/collection_service.dart';
import '../services/feature_module_registry.dart';
import '../services/feature_module_resolver.dart';
import '../services/product_service.dart';
import '../utils/collection_types.dart';
import '../views/collection_detail_view.dart';
import '../views/entry_detail_view.dart';
import '../views/product_detail_view.dart';
import 'route_intents.dart';

/// The composition shell's intent mapping (ADR 0013, A2): opens the route
/// each typed [RouteIntent] names, on the shell branch it belongs to.
@LazySingleton(as: IntentRoutes)
class ShellIntentRoutes implements IntentRoutes {
  @override
  Future<T?> open<T>(
    BuildContext context,
    RouteIntent intent, {
    VoidCallback? onChanged,
  }) => switch (intent) {
    InventoryEntryIntent() => _openEntry<T>(
      context,
      intent,
      onChanged: onChanged,
    ),
    ProductIntent() => _openProduct<T>(context, intent, onChanged: onChanged),
    CollectionIntent() => _openCollection<T>(context, intent),
    _ => throw ArgumentError.value(intent, 'intent', 'no route maps to it'),
  };

  /// Opens one inventory entry's stock detail: the entry names the batch,
  /// so the same product's other batches stay untouched (#712).
  Future<T?> _openEntry<T>(
    BuildContext context,
    InventoryEntryIntent intent, {
    VoidCallback? onChanged,
  }) async {
    final userId = getIt<IAuthService>().getUserId();
    if (userId == null) return null;
    return PageTrail.push<T>(
      context,
      label: 'inventory.detail.title'.tr(),
      builder: (_) => EntryDetailView(
        ownerId: OwnerId(userId),
        entryId: intent.entryId,
        onChanged: onChanged == null ? null : (changed) => onChanged(),
      ),
    );
  }

  Future<T?> _openProduct<T>(
    BuildContext context,
    ProductIntent intent, {
    VoidCallback? onChanged,
  }) async {
    final product = await getIt<ProductService>().getProductById(
      intent.snapshot.productId.value,
    );
    if (product == null || !context.mounted) return null;
    var shown = StockedProduct(product: product);
    if (getIt.isRegistered<OwnedStock>()) {
      final rows = await getIt<OwnedStock>().list(
        product.userId,
        forceRefresh: true,
      );
      shown = rows.where((row) => row.id == product.id).firstOrNull ?? shown;
    }
    if (!context.mounted) return null;
    return PageTrail.push<T>(
      context,
      label: product.name,
      builder: (_) => ProductDetailView(product: shown, onChanged: onChanged),
    );
  }

  Future<T?> _openCollection<T>(
    BuildContext context,
    CollectionIntent intent,
  ) async {
    final collection = await getIt<CollectionService>().getCollection(
      intent.collectionId,
    );
    if (collection == null || !context.mounted) return null;
    if (collection.type == CollectionType.shoppingList &&
        getIt.isRegistered<FeatureModuleResolver>() &&
        !getIt<FeatureModuleResolver>().isEnabled(
          FeatureModuleIds.shoppingLists,
        )) {
      return null;
    }
    final shell = StatefulNavigationShell.maybeOf(context);
    final branch = CollectionNavigation.branchOf(collection.type);
    if (shell == null || shell.widget.currentIndex == branch) {
      return PageTrail.push<T>(
        context,
        label: collection.name,
        builder: (_) => CollectionDetailView(
          collection: collection,
          startEditingTitle: intent.startEditingTitle,
        ),
      );
    }
    CollectionNavigation.requests[collection.type]!.value =
        CollectionOpenRequest(
          collection,
          startEditingTitle: intent.startEditingTitle,
        );
    PageTrail.branches[branch].popTo(null);
    shell.goBranch(branch, initialLocation: true);
    return null;
  }
}
