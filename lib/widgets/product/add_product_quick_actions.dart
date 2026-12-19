import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../services/camera_capability.dart';
import '../../services/feature_module_registry.dart';
import '../../utils/product_add_helper.dart';
import '../../views/add_product_to_collection_view.dart';
import '../collection/quick_import_shopping_dialog.dart';
import '../common/quick_actions.dart';
import '../common/refresh_on_return.dart';
import '../../platform/feature_modules/feature_module_scope.dart';

/// Gives an add button every way to register products on long-press, while
/// [child] keeps its default tap. Camera options show only where they work.
class AddProductQuickActions extends StatefulWidget {
  final ProductAddHelper productAdd;
  final QuickImportShopping quickImport;
  final CameraCapability camera;

  /// The inventory or shopping list the button adds to, if it has one.
  final String? collectionId;
  final bool isShoppingList;

  /// Replaces the receipt scan where the caller records what it added.
  final Future<void> Function()? onScanReceipt;

  /// Reloads after an option added something.
  final Future<void> Function() onChanged;

  final Widget child;

  const AddProductQuickActions({
    super.key,
    required this.productAdd,
    required this.quickImport,
    required this.camera,
    this.collectionId,
    this.isShoppingList = false,
    this.onScanReceipt,
    required this.onChanged,
    required this.child,
  });

  @override
  State<AddProductQuickActions> createState() => _AddProductQuickActionsState();
}

class _AddProductQuickActionsState extends State<AddProductQuickActions> {
  bool _canScanBarcodes = false;
  bool _canScanReceipts = false;

  @override
  void initState() {
    super.initState();
    _detectCamera();
  }

  Future<void> _detectCamera() async {
    final barcodes = await widget.camera.hasCamera();
    final receipts = await widget.camera.canScanReceipts();
    if (!mounted) return;
    setState(() {
      _canScanBarcodes = barcodes;
      _canScanReceipts = receipts;
    });
  }

  Future<void> _run(Future<bool?> Function() option) async {
    if (await option() == true && mounted) await widget.onChanged();
  }

  QuickAction _action(
    String label,
    IconData icon,
    Future<bool?> Function() option,
  ) => QuickAction(
    label: label,
    icon: icon,
    onSelected: () => unawaited(_run(option)),
  );

  @override
  Widget build(BuildContext context) {
    final add = widget.productAdd;
    final id = widget.collectionId;
    // Expiries belong to stock, so a shopping list passes no target there and
    // adds through its picker, as its tap does; the import targets lists only.
    final inventoryId = widget.isShoppingList ? null : id;
    final listId = widget.isShoppingList ? id : null;
    final scanReceipt = widget.onScanReceipt;
    bool enabled(String id) => FeatureModuleScope.isEnabled(context, id);
    // The camera setting can change on another tab.
    return RefreshOnReturn(
      onReturn: _detectCamera,
      child: QuickActions(
        actions: [
          _action(
            'quickActions.manual'.tr(),
            Icons.edit_outlined,
            listId == null
                ? () => add.addManually(context, collectionId: id)
                : () => AddProductToCollectionView.show(context, listId),
          ),
          // Scanning registers stock, which a shopping list does not hold.
          if (_canScanBarcodes &&
              !widget.isShoppingList &&
              enabled(FeatureModuleIds.barcodeScan))
            _action(
              'quickActions.barcode'.tr(),
              Icons.qr_code_scanner,
              () => add.startAddProductFlow(context, collectionId: id),
            ),
          if (enabled(FeatureModuleIds.expiryTracking))
            _action(
              'quickActions.expiry'.tr(),
              Icons.event_outlined,
              () =>
                  add.startExpiryFirstFlow(context, collectionId: inventoryId),
            ),
          if (_canScanReceipts && enabled(FeatureModuleIds.receiptScan))
            _action(
              'quickActions.receipt'.tr(),
              Icons.receipt_long,
              scanReceipt == null
                  ? () => add.scanReceipt(context, collectionId: inventoryId)
                  // The replacement reloads on its own.
                  : () => scanReceipt().then((_) => false),
            ),
          if (enabled(FeatureModuleIds.shoppingLists))
            _action(
              'quickActions.import'.tr(),
              Icons.playlist_add,
              () => widget.quickImport.show(context, collectionId: listId),
            ),
        ],
        child: widget.child,
      ),
    );
  }
}
