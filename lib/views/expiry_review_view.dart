import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../contracts/ids.dart';
import '../controllers/expiry_review_queue.dart';
import '../domains/inventory/api.dart';
import '../models/stocked_product.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../service_locator.dart';
import '../services/feature_module_registry.dart';
import '../services/owned_stock.dart';
import '../services/product_service.dart';
import '../utils/expiry_capture.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/expiry/expiry_date_input.dart';

class ExpiryReviewView extends StatefulWidget {
  final List<StockedProduct> products;
  final ProductService service;
  final ExpiryCapture capture;
  const ExpiryReviewView({
    super.key,
    required this.products,
    required this.service,
    required this.capture,
  });
  @override
  State<ExpiryReviewView> createState() => _ExpiryReviewViewState();
}

class _ExpiryReviewViewState extends State<ExpiryReviewView> {
  late final _products = {for (final p in widget.products) p.id: p};
  bool _all = false;
  bool _saving = false;
  bool _closingForModule = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_closingForModule &&
        !FeatureModuleScope.isEnabled(
          context,
          FeatureModuleIds.expiryTracking,
        )) {
      _closingForModule = true;
      scheduleModuleOffPop(context);
    }
  }

  Future<void> _confirm(EstimatedBatch batch, DateTime date) async {
    if (_saving) return;
    if (!FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.expiryTracking,
    )) {
      return;
    }
    setState(() => _saving = true);
    try {
      final entryId = batch.entry.inventoryEntryId;
      if (getIt.isRegistered<InventoryEntryApi>() && entryId != null) {
        await getIt<InventoryEntryApi>().setEntryExpiry(
          OwnerId(batch.product.userId),
          InventoryEntryId(entryId),
          expiryDate: date,
          estimated: false,
          registeredAt: batch.entry.registeredAt,
        );
      } else {
        await widget.service.confirmExpiry(batch.product.id, batch.entry, date);
      }
      await _refresh(batch.product);
    } catch (_) {
      await _refresh(batch.product);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('batchExpiry.saveError'.tr())));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Drops or updates a product that changed elsewhere, so the queue moves on.
  Future<void> _refresh(StockedProduct stale) async {
    try {
      final current = await getIt<OwnedStock>().list(
        stale.userId,
        forceRefresh: true,
      );
      final fresh = current.where((p) => p.id == stale.id).firstOrNull;
      if (fresh == null) {
        _products.remove(stale.id);
      } else {
        _products[stale.id] = fresh;
      }
    } catch (_) {
      // Keep the queued batch so the write can be retried.
    }
  }

  @override
  Widget build(BuildContext context) {
    final queue = expiryReviewQueue(_products.values, includeLongLife: _all);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !AppBreadcrumbs.handlesBack(context),
        title: Text('batchExpiry.title'.tr()),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            value: _all,
            title: Text('batchExpiry.includeLongLife'.tr()),
            onChanged: (v) => setState(() => _all = v),
          ),
          if (queue.isEmpty) Text('batchExpiry.noneToConfirm'.tr()),
          if (queue.firstOrNull case final batch?) ...[
            Text(
              batch.product.name,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              DateFormat.yMMMd(
                context.locale.toString(),
              ).format(batch.entry.expirationDate),
            ),
            AbsorbPointer(
              absorbing: _saving,
              child: ExpiryDateInput(
                expiryCapture: widget.capture,
                date: batch.entry.expirationDate,
                onChanged: (v) => _confirm(batch, v),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
