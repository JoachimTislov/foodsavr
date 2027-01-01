import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/adaptive_layout.dart';
import '../controllers/pending_items_controller.dart';
import '../interfaces/i_auth_service.dart';
import '../interfaces/i_receipt_repository.dart';
import '../models/receipt_record.dart';
import '../service_locator.dart';
import '../services/camera_capability.dart';
import '../services/feature_module_registry.dart';
import '../utils/startup_loader.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/common/retry_scaffold.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../widgets/receipt/receipt_details_sheet.dart';
import '../widgets/receipt/receipt_list_tile.dart';
import 'pending_items_view.dart';
import 'receipt_scan_view.dart';
import '../services/product_service.dart';

/// Every receipt the user registered, newest first.
class ReceiptListView extends StatefulWidget {
  const ReceiptListView({super.key});

  @override
  State<ReceiptListView> createState() => _ReceiptListViewState();
}

class _ReceiptListViewState extends State<ReceiptListView> {
  late final String? _userId = getIt<IAuthService>().getUserId();
  late final IReceiptRepository _receipts = getIt<IReceiptRepository>();
  late final PendingItemsController _pending = getIt<PendingItemsController>();

  List<ReceiptRecord> _records = const [];
  int _pendingCount = 0;

  /// The scan action stays hidden where the platform cannot scan (#1251).
  bool _canScanReceipts = false;

  @override
  void initState() {
    super.initState();
    _pendingCount = _pending.countFor(_userId);
    _pending.addListener(_onPendingChanged);
    getIt<CameraCapability>().canScanReceipts().then((canScan) {
      if (mounted) setState(() => _canScanReceipts = canScan);
    });
  }

  @override
  void dispose() {
    _pending.removeListener(_onPendingChanged);
    super.dispose();
  }

  /// Follows the number of lines awaiting review, so the banner below the
  /// app bar appears and clears as reviews come and go. The reviews
  /// themselves stay session state in the controller (ADR 0013 D5).
  void _onPendingChanged() {
    final count = _pending.countFor(_userId);
    if (count == _pendingCount) return;
    if (mounted) setState(() => _pendingCount = count);
  }

  Future<void> _load() async {
    final userId = _userId;
    if (userId == null) return;
    final records = await _receipts.list(userId);
    if (mounted) setState(() => _records = records);
  }

  Future<void> _scan() async {
    final userId = _userId;
    if (userId == null) return;
    var reloaded = false;
    final ingested = await ReceiptScanView.show(
      context,
      userId: userId,
      onIngested: (_) {
        reloaded = true;
        unawaited(_load());
      },
    );
    if (ingested == true && !reloaded) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return RetryScaffold(
      appBar: AppBar(
        title: Text('receipt.listTitle'.tr()),
        automaticallyImplyLeading: !AppBreadcrumbs.handlesBack(context),
      ),
      onRefresh: _load,
      onFirstLoad: () {
        if (getIt.isRegistered<StartupLoaderGate>()) {
          getIt<StartupLoaderGate>().ready();
        }
      },
      isBodyScrollable: _records.isNotEmpty,
      body: _records.isEmpty
          ? Column(
              children: [
                ?_pendingBanner,
                Expanded(
                  child: EmptyStateWidget(
                    icon: Icons.receipt_long_outlined,
                    title: 'receipt.emptyTitle'.tr(),
                    subtitle: 'receipt.emptySubtitle'.tr(),
                    actions: [
                      if (FeatureModuleScope.isEnabled(
                            context,
                            FeatureModuleIds.receiptScan,
                          ) &&
                          _canScanReceipts)
                        FilledButton.icon(
                          onPressed: _scan,
                          icon: const Icon(Icons.document_scanner_outlined),
                          label: Text('receipt.scanShort'.tr()),
                        ),
                    ],
                  ),
                ),
              ],
            )
          : ListView(
              children: [
                ContentConstraint(
                  maxWidth: AdaptiveLayout.pageMaxWidth,
                  child: Column(
                    children: [
                      ?_pendingBanner,
                      for (final record in _records)
                        ReceiptListTile(
                          record: record,
                          onTap: () => ReceiptDetailsSheet.show(
                            context,
                            record,
                            getIt<ProductService>(),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  /// The way back into the review of lines a scan held back (#739): shown
  /// while lines await a decision for this user, hidden otherwise.
  Widget? get _pendingBanner {
    if (_pendingCount == 0) return null;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.fact_check_outlined),
        title: Text(
          'pendingItems.needCheck'.plural(
            _pendingCount,
            namedArgs: {'count': '$_pendingCount'},
          ),
        ),
        trailing: FilledButton.tonal(
          onPressed: () => PendingItemsView.open(context),
          child: Text('pendingItems.openReview'.tr()),
        ),
        onTap: () => PendingItemsView.open(context),
      ),
    );
  }
}
