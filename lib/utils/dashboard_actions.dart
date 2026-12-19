import 'package:flutter/material.dart';
import 'package:injectable/injectable.dart';

import '../models/dashboard_insights.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../services/feature_module_registry.dart';
import '../views/batch_expiry_view.dart';
import 'collection_create_flow.dart';
import 'collection_types.dart';
import 'product_add_helper.dart';

/// Runs the dashboard actions shared by the insight tiles and the quick
/// actions.
@lazySingleton
class DashboardActions {
  const DashboardActions(this._productAdd, this._collectionCreate);

  final ProductAddHelper _productAdd;
  final CollectionCreateFlow _collectionCreate;

  /// Runs [action]; true when it changed the user's data.
  Future<bool> run(BuildContext context, DashboardAction action) {
    return switch (action) {
      DashboardAction.addProduct =>
        _productAdd.startAddProductFlow(context).then((r) => r == true),
      DashboardAction.addExpiry => BatchExpiryView.show(
        context,
      ).then((r) => r == true),
      DashboardAction.scanReceipt => _productAdd.scanReceipt(context),
      DashboardAction.createShoppingList =>
        FeatureModuleScope.isEnabled(context, FeatureModuleIds.shoppingLists)
            ? _collectionCreate
                  .run(context, CollectionType.shoppingList)
                  .then((collection) => collection != null)
            : Future.value(false),
    };
  }
}
