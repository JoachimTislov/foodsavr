import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:core/core.dart';
import 'package:go_router/go_router.dart';
import 'package:injectable/injectable.dart';

import '../app/route_intents.dart';
import '../contracts/contracts.dart';
import '../controllers/collection_preferences_controller.dart';
import '../domains/catalog/api.dart';
import '../interfaces/i_auth_service.dart';
import '../models/registration_draft.dart';
import '../services/camera_capability.dart';
import '../services/feature_module_registry.dart';
import '../services/scan_stock_service.dart';
import '../views/batch_expiry_view.dart';
import '../views/product_form_view.dart';
import '../views/receipt_scan_view.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import 'barcode_scan_action.dart';
import 'localization.dart';
import 'user_error.dart';

@lazySingleton
class ProductAddHelper {
  const ProductAddHelper(
    this._preferences,
    this._authService,
    this._scans,
    this._camera,
    this._errors,
    this._routes,
  );

  final CollectionPreferencesController _preferences;
  final IAuthService _authService;
  final ScanStockService _scans;
  final CameraCapability _camera;
  final UserErrors _errors;
  final IntentRoutes _routes;

  /// Starts with the barcode scanner where the camera can scan and barcode
  /// scanning is on, and otherwise opens the Add Product modal with its
  /// barcode and name lookup.
  Future<bool?> startAddProductFlow(
    BuildContext context, {
    String? collectionId,
  }) async {
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return null;
    }
    final scanning = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.barcodeScan,
    );
    final canScan = scanning && await _camera.hasCamera();
    if (!context.mounted) return false;
    if (!canScan) {
      return addManually(context, collectionId: collectionId);
    }
    final result = await context.push<Object>(
      Uri(
        path: '/barcode-scan',
        queryParameters: collectionId == null
            ? null
            : {'collection': collectionId},
      ).toString(),
    );
    if (!context.mounted) return false;
    if (result is bool) return result;
    return finishAddProductFlow(context, result, collectionId: collectionId);
  }

  /// Opens the Add Product modal without scanning.
  Future<bool?> addManually(BuildContext context, {String? collectionId}) {
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return Future<bool?>.value();
    }
    return ProductFormView.show(context, collectionId: collectionId);
  }

  /// Scans a receipt into [collectionId], or the default inventory; true when
  /// it added products. Does nothing while receipt scanning is off.
  Future<bool> scanReceipt(BuildContext context, {String? collectionId}) async {
    final userId = _authService.getUserId();
    if (userId == null ||
        !FeatureModuleScope.isEnabled(context, FeatureModuleIds.receiptScan)) {
      return false;
    }
    final ingested = await ReceiptScanView.show(
      context,
      userId: userId,
      collectionId: collectionId,
    );
    return ingested == true;
  }

  /// Opens the batch expiry session: pick or scan a product, capture its
  /// expiry, repeat.
  Future<bool?> startExpiryFirstFlow(
    BuildContext context, {
    String? collectionId,
  }) {
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return Future<bool?>.value();
    }
    return BatchExpiryView.show(context, collectionId: collectionId);
  }

  /// Completes the flow with what the scanner returned: a barcode, a [Gs1Code],
  /// a chosen [CatalogEntry] candidate, a [RegistrationDraft], or a
  /// [BarcodeScanAction].
  ///
  /// A GS1 code is looked up by [Gs1Code.barcode]. [confirmedExpiry], or the
  /// code's [Gs1Code.bestExpiry], is stored as a confirmed date.
  Future<bool?> finishAddProductFlow(
    BuildContext context,
    Object? result, {
    String? collectionId,
    DateTime? confirmedExpiry,
  }) async {
    if (result == BarcodeScanAction.addWithoutBarcode) {
      return await ProductFormView.show(context, collectionId: collectionId);
    }
    if (result == BarcodeScanAction.expiryFirst) {
      return await startExpiryFirstFlow(context, collectionId: collectionId);
    }
    if (result is CatalogEntry) {
      return await ProductFormView.show(
        context,
        candidate: result,
        collectionId: collectionId,
      );
    }
    if (result is RegistrationDraft) {
      return await ProductFormView.show(
        context,
        prefill: result,
        collectionId: collectionId,
      );
    }
    if (result is Gs1Code) {
      return finishAddProductFlow(
        context,
        result.barcode,
        collectionId: collectionId,
        confirmedExpiry: confirmedExpiry ?? result.bestExpiry,
      );
    }
    if (result is String && result.isNotEmpty) {
      final parsed = Gs1Code.parse(result);
      if (parsed != null) {
        return finishAddProductFlow(
          context,
          parsed,
          collectionId: collectionId,
          confirmedExpiry: confirmedExpiry ?? parsed.bestExpiry,
        );
      }
    }
    if (result is! String || result.isEmpty) return false;
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory) ||
        !FeatureModuleScope.isEnabled(context, FeatureModuleIds.barcodeScan)) {
      return false;
    }

    collectionId ??= await _preferences.resolveDefaultInventoryId();
    if (!context.mounted) return false;

    final userId = _authService.getUserId();
    if (userId == null) return false;

    final messenger = ScaffoldMessenger.of(context);
    var loadingOpen = false;
    try {
      // Show loading indicator
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );
      loadingOpen = true;

      final addResult = await _scans.addByBarcode(
        ownerId: OwnerId(userId),
        barcode: result,
        confirmedExpiry: confirmedExpiry,
        locationId: collectionId,
      );

      if (!context.mounted) return false;
      Navigator.of(
        context,
        rootNavigator: true,
      ).pop(); // Dismiss loading indicator
      loadingOpen = false;

      switch (addResult) {
        case final ScanStockUnknown unknown:
          messenger.showSnackBar(
            SnackBar(content: Text('product.barcodeNotFound'.tr())),
          );
          return await ProductFormView.show(
            context,
            prefill: RegistrationDraft(
              barcode: unknown.barcode,
              source: IngestionSource.barcode,
              undatedQuantity: unknown.confirmedExpiry == null ? 1 : 0,
              batches: [
                if (unknown.confirmedExpiry case final date?)
                  DraftBatch(
                    quantity: 1,
                    expiryDate: date,
                    registeredAt: DateTime.now(),
                  ),
              ],
            ),
            collectionId: collectionId,
          );
        case final ScanStockQueuedOffline offline:
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                '${'product.barcodeOffline'.tr()} ${'product.barcodeCreated'.tr(namedArgs: {'name': offline.placeholder.name})}',
              ),
            ),
          );
          return true;
        case final ScanStockAdded added:
          final expiryDays = added.estimatedDays;
          final expiryMsg = 'product.barcodeAssumedExpiry'.trWith(
            namedArgs: {'days': '$expiryDays'},
            when: expiryDays != null,
          );
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                (added.matchedExisting
                        ? 'product.barcodeMatched'.tr(
                            namedArgs: {'name': added.entry.name},
                          )
                        : 'product.barcodeCreated'.tr(
                            namedArgs: {'name': added.entry.name},
                          )) +
                    expiryMsg,
              ),
            ),
          );

          if (!context.mounted) return false;
          await _routes.open<void>(
            context,
            InventoryEntryIntent(added.entryId),
          );
          return true;
      }
    } catch (e, stack) {
      if (!context.mounted) return false;
      if (loadingOpen) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).pop(); // Dismiss loading indicator
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            _errors.message(e, 'product.barcodeAddError'.tr(), stack),
          ),
        ),
      );
      return false;
    }
  }
}
