import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../platform/feature_modules/feature_module_scope.dart';
import '../../services/camera_capability.dart';
import '../../services/feature_module_registry.dart';
import '../../utils/collection_create_flow.dart';
import '../../utils/collection_types.dart';
import '../../utils/product_add_helper.dart';
import '../common/kickstart_card.dart';
import 'create_collection_button.dart';

/// The empty state for a user without any collection of [type].
class CollectionKickstartCard extends StatefulWidget {
  final CollectionType type;

  /// Reloads the owner after an action that changed the user's data.
  final Future<void> Function() onChanged;

  /// Fills the available width instead of stopping at the card's maximum.
  final bool fillWidth;
  final bool offerRegistration;

  final ProductAddHelper productAdd;
  final CollectionCreateFlow createFlow;
  final CameraCapability camera;

  const CollectionKickstartCard({
    super.key,
    required this.type,
    required this.onChanged,
    required this.productAdd,
    required this.createFlow,
    required this.camera,
    this.fillWidth = false,
    this.offerRegistration = true,
  });

  @override
  State<CollectionKickstartCard> createState() =>
      _CollectionKickstartCardState();
}

class _CollectionKickstartCardState extends State<CollectionKickstartCard> {
  /// The scan label is offered only where a camera can scan (#1251).
  bool _canScanBarcodes = false;

  @override
  void initState() {
    super.initState();
    widget.camera.hasCamera().then((canScan) {
      if (mounted) setState(() => _canScanBarcodes = canScan);
    });
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.type;
    final isShoppingList = type == CollectionType.shoppingList;
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      isShoppingList
          ? FeatureModuleIds.shoppingLists
          : FeatureModuleIds.inventory,
    );
    // Without a camera the flow opens the manual Add Product form, so the
    // action must not promise a scanner.
    final scansBarcodes =
        _canScanBarcodes &&
        FeatureModuleScope.isEnabled(context, FeatureModuleIds.barcodeScan);
    return KickstartCard(
      width: widget.fillWidth ? double.infinity : KickstartCard.maxWidth,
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
            onCreated: widget.onChanged,
            createFlow: widget.createFlow,
          ),
      ],
      secondaryActions: [
        if (!isShoppingList) ...[
          if (widget.offerRegistration &&
              FeatureModuleScope.isEnabled(
                context,
                FeatureModuleIds.expiryTracking,
              ))
            TextButton(
              onPressed: () async {
                if (await widget.productAdd.startExpiryFirstFlow(context) ==
                    true) {
                  await widget.onChanged();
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
          if (writesOn &&
              _canScanBarcodes &&
              FeatureModuleScope.isEnabled(
                context,
                FeatureModuleIds.barcodeScan,
              ))
            TextButton.icon(
              onPressed: () async {
                final added = await widget.productAdd.startAddProductFlow(
                  context,
                );
                if (added == true) await widget.onChanged();
              },
              icon: Icon(scansBarcodes ? Icons.qr_code_scanner : Icons.add),
              label: Text(
                scansBarcodes ? 'product.scanBarcode'.tr() : 'product.add'.tr(),
              ),
            ),
        ],
      ],
    );
  }
}
