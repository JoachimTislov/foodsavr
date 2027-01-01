import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';

import '../constants/adaptive_layout.dart';
import '../contracts/domain_event.dart';
import '../contracts/ids.dart';
import '../domains/history/api.dart';
import '../interfaces/i_auth_service.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../service_locator.dart';
import '../services/camera_capability.dart';
import '../services/feature_module_registry.dart';
import '../services/purchase_history_service.dart';
import '../utils/startup_loader.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/common/retry_scaffold.dart';
import '../widgets/history/purchase_history_lines.dart';
import '../widgets/history/purchase_history_tile.dart';
import 'receipt_scan_view.dart';

/// What the owner bought, newest first, with no shopping suggestions.
class PurchaseHistoryView extends StatefulWidget {
  const PurchaseHistoryView({super.key});

  /// Path segment under `/dashboard`.
  static const segment = 'purchases';

  /// Location of this surface in the shell.
  static const path = '/dashboard/$segment';

  @override
  State<PurchaseHistoryView> createState() => _PurchaseHistoryViewState();
}

class _PurchaseHistoryViewState extends State<PurchaseHistoryView> {
  late final String? _userId = getIt<IAuthService>().getUserId();
  late final HistoryApi? _history = getIt.isRegistered<HistoryApi>()
      ? getIt<HistoryApi>()
      : null;
  late final PurchaseHistoryService _purchases =
      getIt<PurchaseHistoryService>();

  List<PurchaseHistoryLine> _lines = const [];

  /// The scan action stays hidden where the platform cannot scan (#1251).
  bool _canScanReceipts = false;

  @override
  void initState() {
    super.initState();
    getIt<CameraCapability>().canScanReceipts().then((canScan) {
      if (mounted) setState(() => _canScanReceipts = canScan);
    });
  }

  Future<void> _load() async {
    try {
      final lines = await _read();
      if (mounted) setState(() => _lines = lines);
    } catch (error, stack) {
      if (getIt.isRegistered<Logger>()) {
        getIt<Logger>().w(
          'Could not load purchase history',
          error: error,
          stackTrace: stack,
        );
      }
      rethrow;
    }
  }

  /// Observed purchases and receipt entries already stored for this owner.
  ///
  /// Reads only. Recording, withdrawing, and archiving stay with the services
  /// that own those commands.
  Future<List<PurchaseHistoryLine>> _read() async {
    final userId = _userId;
    if (userId == null) return const [];
    final history = _history;
    final events = history == null
        ? const <DomainEvent>[]
        : await history.query(
            HistoryQuery(
              ownerId: OwnerId(userId),
              types: const {'purchase.recorded'},
            ),
          );
    final local = await _purchases.load(userId);
    return purchaseHistoryLines(events: events, local: local);
  }

  /// Opens the receipt scanner. A scan shows up here once a purchase fact
  /// has been recorded for it.
  Future<void> _scan() async {
    final userId = _userId;
    if (userId == null || !mounted) return;
    final ingested = await ReceiptScanView.show(context, userId: userId);
    if (ingested != true || !mounted) return;
    // Keep the successful scan even if the follow-up read fails; surface
    // the load error without bypassing RetryScaffold's pull-to-refresh path.
    try {
      final lines = await _read();
      if (mounted) setState(() => _lines = lines);
    } catch (error, stack) {
      if (getIt.isRegistered<Logger>()) {
        getIt<Logger>().w(
          'Could not reload purchase history after scan',
          error: error,
          stackTrace: stack,
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('purchaseHistory.loadError'.tr())),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scanEnabled =
        FeatureModuleScope.isEnabled(context, FeatureModuleIds.receiptScan) &&
        _canScanReceipts;
    final storeSyncEnabled = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.storePurchaseSync,
    );
    return RetryScaffold(
      appBar: AppBar(
        title: Text('purchaseHistory.title'.tr()),
        automaticallyImplyLeading: !AppBreadcrumbs.handlesBack(context),
      ),
      onRefresh: _load,
      onFirstLoad: () {
        if (getIt.isRegistered<StartupLoaderGate>()) {
          getIt<StartupLoaderGate>().ready();
        }
      },
      errorMessage: 'purchaseHistory.loadError'.tr(),
      isBodyScrollable: _lines.isNotEmpty,
      body: _lines.isEmpty
          ? EmptyStateWidget(
              icon: Icons.receipt_long_outlined,
              title: 'purchaseHistory.emptyTitle'.tr(),
              subtitle: 'purchaseHistory.emptySubtitle'.tr(),
              actions: [
                if (scanEnabled)
                  FilledButton.icon(
                    onPressed: _userId == null ? null : _scan,
                    icon: const Icon(Icons.document_scanner_outlined),
                    label: Text('purchaseHistory.scanReceipt'.tr()),
                  ),
                if (storeSyncEnabled)
                  OutlinedButton.icon(
                    onPressed: () => context.go('/settings'),
                    icon: const Icon(Icons.hub_outlined),
                    label: Text('purchaseHistory.connectStore'.tr()),
                  ),
              ],
            )
          : ListView(
              children: [
                ContentConstraint(
                  maxWidth: AdaptiveLayout.pageMaxWidth,
                  child: Column(
                    children: [
                      for (final line in _lines)
                        PurchaseHistoryTile(line: line),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
