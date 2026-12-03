import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/adaptive_layout.dart';
import '../controllers/activity_controller.dart';
import '../interfaces/i_activity_repository.dart';
import '../interfaces/i_auth_service.dart';
import '../models/activity_entry.dart';
import '../service_locator.dart';
import '../services/product_service.dart';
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
  late final ActivityController _controller = ActivityController(
    getIt<IActivityRepository>(),
    getIt<ProductService>(),
    getIt<IAuthService>().getUserId(),
  );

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
    await _guard(() => _controller.revert(entry), 'activity.revertError'.tr());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final entries = _controller.entries;
      final empty = entries.isEmpty && !_controller.hasMore;
      return RetryScaffold(
        appBar: AppBar(
          title: Text('activity.title'.tr()),
          automaticallyImplyLeading: !AppBreadcrumbs.handlesBack(context),
        ),
        onRefresh: _controller.refresh,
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
                        for (final entry in entries)
                          ActivityTile(
                            key: ValueKey(entry.id),
                            entry: entry,
                            onRevert: _controller.reverting == null
                                ? () => _revert(entry)
                                : null,
                          ),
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
