import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/adaptive_layout.dart';
import '../controllers/activity_controller.dart';
import '../contracts/domain_lifecycle.dart';
import '../domains/insights/api.dart';
import '../domains/inventory/api.dart';
import '../interfaces/i_activity_repository.dart';
import '../interfaces/i_auth_service.dart';
import '../models/activity_entry.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../service_locator.dart';
import '../services/feature_module_registry.dart';
import '../services/product_service.dart';
import '../utils/startup_loader.dart';
import '../utils/user_error.dart';
import '../widgets/activity/activity_tile.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/common/retry_scaffold.dart';

/// What changed in the inventory and why, newest first, with revert.
class ActivityView extends StatefulWidget {
  const ActivityView({super.key});

  @override
  State<ActivityView> createState() => _ActivityViewState();
}

class _ActivityViewState extends State<ActivityView> {
  bool _closingForModule = false;

  late final ActivityController _controller = ActivityController(
    getIt<IActivityRepository>(),
    getIt<ProductService>(),
    getIt<IAuthService>().getUserId(),
    insightsApi: getIt.isRegistered<InsightsApi>()
        ? getIt<InsightsApi>()
        : null,
    inventoryApi: getIt.isRegistered<InventoryApi>()
        ? getIt<InventoryApi>()
        : null,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_closingForModule &&
        !FeatureModuleScope.isEnabled(context, FeatureModuleIds.activity)) {
      _closingForModule = true;
      scheduleModuleOffPop(context);
    }
  }

  bool get _activityOn =>
      FeatureModuleScope.isEnabled(context, FeatureModuleIds.activity);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Runs [action] and reports a failure in a snackbar.
  Future<void> _guard(Future<void> Function() action, String error) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
    } catch (e, stack) {
      messenger.showSnackBar(
        SnackBar(content: Text(getIt<UserErrors>().message(e, error, stack))),
      );
    }
  }

  Future<void> _revert(ActivityEntry entry) async {
    if (!_activityOn) return;
    if (entry is ImportEntry) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('activity.revertImportTitle'.tr()),
          content: Text(
            'activity.revertImportBody'.tr(
              namedArgs: {'count': '${entry.itemCount}'},
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text('common.cancel'.tr()),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text('activity.revert'.tr()),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    if (!_activityOn) return;
    await _guard(() => _controller.revert(entry), 'activity.revertError'.tr());
  }

  /// Reverts a domain history entry; a paused domain explains itself.
  Future<void> _revertDomain(DomainActivityRow row) async {
    if (!_activityOn) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _controller.revertDomain(row.entry);
    } on DomainPausedException {
      messenger.showSnackBar(
        SnackBar(content: Text('activity.domainPaused'.tr())),
      );
    } catch (e, stack) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            getIt<UserErrors>().message(e, 'activity.revertError'.tr(), stack),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final rows = _controller.rows;
      final empty = rows.isEmpty && !_controller.hasMore;
      return RetryScaffold(
        appBar: AppBar(
          title: Text('activity.title'.tr()),
          automaticallyImplyLeading: !AppBreadcrumbs.handlesBack(context),
        ),
        onRefresh: _controller.refresh,
        onFirstLoad: () {
          if (getIt.isRegistered<StartupLoaderGate>()) {
            getIt<StartupLoaderGate>().ready();
          }
        },
        isBodyScrollable: !empty,
        body: empty
            ? EmptyStateWidget(
                icon: Icons.history,
                title: 'activity.emptyTitle'.tr(),
                subtitle: 'activity.emptySubtitle'.tr(),
              )
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  ContentConstraint(
                    maxWidth: AdaptiveLayout.pageMaxWidth,
                    child: Column(
                      children: [
                        for (final row in rows)
                          switch (row) {
                            final LegacyActivityRow row => ActivityTile(
                              key: ValueKey(row.key),
                              entry: row.entry,
                              onRevert: _controller.reverting == null
                                  ? () => _revert(row.entry)
                                  : null,
                            ),
                            final DomainActivityRow row => DomainActivityTile(
                              key: ValueKey(row.key),
                              entry: row.entry,
                              reverted: row.reverted,
                              onRevert:
                                  row.canRevert && _controller.reverting == null
                                  ? () => _revertDomain(row)
                                  : null,
                            ),
                          },
                        if (_controller.hasMore)
                          TextButton(
                            onPressed: () => _guard(
                              _controller.loadMore,
                              'common.error_loading_data'.tr(),
                            ),
                            child: Text('activity.loadMore'.tr()),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      );
    },
  );
}
