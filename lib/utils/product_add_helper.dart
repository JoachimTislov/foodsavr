import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr_core/foodsavr_core.dart';
import 'package:go_router/go_router.dart';
import 'package:injectable/injectable.dart';

import '../controllers/preferences_controller.dart';
import '../interfaces/i_auth_service.dart';
import '../services/camera_capability.dart';
import '../services/open_food_facts_client.dart';
import '../services/product_service.dart';
import '../services/collection_service.dart';
import '../services/feature_module_registry.dart';
import '../routes/page_trail.dart';
import '../views/batch_expiry_view.dart';
import '../views/expiry_scan_view.dart';
import '../views/product_form_view.dart';
import '../views/product_detail_view.dart';
import '../views/receipt_scan_view.dart';
import '../widgets/dashboard/dashboard_entry_points.dart';
import 'expiry_date_picker.dart';
import 'localization.dart';
import 'user_error.dart';

enum BarcodeScanAction { addWithoutBarcode, expiryFirst }

@lazySingleton
class ProductAddHelper {
  const ProductAddHelper(
    this._preferences,
    this._authService,
    this._productService,
    this._collectionService,
    this._camera,
    this._errors,
  );

  final PreferencesController _preferences;
  final IAuthService _authService;
  final ProductService _productService;
  final CollectionService _collectionService;
  final CameraCapability _camera;
  final UserErrors _errors;

  /// Starts with the barcode scanner where the camera can scan and barcode
  /// scanning is on, and otherwise opens the Add Product modal with its
  /// barcode and name lookup.
  Future<bool?> startAddProductFlow(
    BuildContext context, {
    String? collectionId,
  }) async {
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
  Future<bool?> addManually(BuildContext context, {String? collectionId}) =>
      ProductFormView.show(context, collectionId: collectionId);

  /// Scans a receipt into [collectionId], or the default inventory; true when
  /// it added products. Does nothing while receipt scanning is off.
  Future<bool> scanReceipt(BuildContext context, {String? collectionId}) async {
    final userId = _authService.getUserId();
    if (userId == null ||
        !FeatureModuleScope.isEnabled(context, FeatureModuleIds.receiptScan)) {
      return false;
    }
    final ingested = await Navigator.of(context, rootNavigator: true)
        .push<bool>(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) =>
                ReceiptScanView(userId: userId, collectionId: collectionId),
          ),
        );
    return ingested == true;
  }

  /// Opens the batch expiry session: pick or scan a product, capture its
  /// expiry, repeat.
  Future<bool?> startExpiryFirstFlow(
    BuildContext context, {
    String? collectionId,
  }) => BatchExpiryView.show(context, collectionId: collectionId);

  /// Captures an expiry date: scanned where the camera can, picked otherwise.
  Future<bool> canScanExpiry() => _camera.hasTextScanner();

  Future<DateTime?> scanExpiry(BuildContext context) =>
      ExpiryScanView.show(context);

  Future<DateTime?> pickExpiry(BuildContext context, DateTime? current) =>
      pickExpiryDate(
        context,
        initialDate: current,
        expiringSoonDays: _preferences.expiringSoonDays,
      );

  /// Completes the flow with what the scanner returned: a barcode, a [Gs1Code],
  /// a chosen [OffProductData] candidate, or a [BarcodeScanAction].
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
    if (result is OffProductData) {
      return await ProductFormView.show(
        context,
        candidate: result,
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

    collectionId ??= await _preferences.resolveDefaultInventoryId();
    if (!context.mounted) return false;

    final productService = _productService;
    final collectionService = _collectionService;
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

      final addResult = await productService.addOrIncrementByBarcode(
        userId: userId,
        barcode: result,
        languageCode: context.locale.languageCode,
        confirmedExpiry: confirmedExpiry,
      );

      if (!context.mounted) return false;
      Navigator.of(
        context,
        rootNavigator: true,
      ).pop(); // Dismiss loading indicator
      loadingOpen = false;

      if (addResult.notFound) {
        messenger.showSnackBar(
          SnackBar(content: Text('product.barcodeNotFound'.tr())),
        );
        return await ProductFormView.show(
          context,
          prefill: addResult.product,
          collectionId: collectionId,
        );
      } else {
        if (collectionId != null) {
          // The scan already saved the product; a failed assignment is
          // reported without failing (and so repeating) the scan.
          try {
            await collectionService.addProductToCollection(
              collectionId,
              addResult.product.id,
            );
          } catch (e) {
            messenger.showSnackBar(
              SnackBar(
                content: Text(
                  'product.addToInventoryError'.tr(namedArgs: {'error': '$e'}),
                ),
              ),
            );
          }
        }

        if (!context.mounted) return false;

        final expiryDays = addResult.estimatedExpiryDays;
        final expiryMsg = 'product.barcodeAssumedExpiry'.trWith(
          namedArgs: {'days': '$expiryDays'},
          when: expiryDays != null,
        );

        messenger.showSnackBar(
          SnackBar(
            content: Text(
              addResult.offline
                  ? 'product.barcodeOffline'.tr()
                  : (addResult.matchedExisting
                            ? 'product.barcodeMatched'.tr(
                                namedArgs: {'name': addResult.product.name},
                              )
                            : 'product.barcodeCreated'.tr(
                                namedArgs: {'name': addResult.product.name},
                              )) +
                        expiryMsg,
            ),
          ),
        );

        // Show the product after adding it
        await PageTrail.push<void>(
          context,
          label: addResult.product.name,
          builder: (_) => ProductDetailView(product: addResult.product),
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
