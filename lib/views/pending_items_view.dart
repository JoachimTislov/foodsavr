import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:watch_it/watch_it.dart';

import '../constants/material3_config.dart';
import '../controllers/pending_items_controller.dart';
import '../interfaces/i_auth_service.dart';
import '../service_locator.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/pending/pending_review_card.dart';

/// Lets the user add or discard the scanned receipt lines that were not
/// matched confidently enough to add on their own (#193).
class PendingItemsView extends WatchingWidget {
  const PendingItemsView({super.key});

  static const path = '/pending-items';

  /// Opens the review above the whole app.
  static Future<void> open(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router != null) return router.push<void>(path);
    return Navigator.of(
      context,
      rootNavigator: true,
    ).push<void>(MaterialPageRoute(builder: (_) => const PendingItemsView()));
  }

  @override
  Widget build(BuildContext context) {
    final controller = watchIt<PendingItemsController>();
    final reviews = controller.reviewsFor(getIt<IAuthService>().getUserId());

    return Scaffold(
      appBar: AppBar(title: Text('pendingItems.title'.tr())),
      body: SafeArea(
        child: reviews.isEmpty
            ? EmptyStateWidget(
                icon: Icons.fact_check_outlined,
                title: 'pendingItems.emptyTitle'.tr(),
                subtitle: 'pendingItems.emptySubtitle'.tr(),
              )
            : ListView(
                padding: const EdgeInsets.all(Material3Config.spacing16),
                children: [
                  ContentConstraint(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'pendingItems.intro'.tr(),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        for (final review in reviews) ...[
                          const SizedBox(height: Material3Config.spacing16),
                          PendingReviewCard(
                            review: review,
                            onKeep: (item, keep) =>
                                controller.setKeep(review, item, keep),
                            onUseSuggestion: (item, use) =>
                                controller.setUseSuggestion(review, item, use),
                            onKeepAll: (keep) =>
                                controller.setAll(review, keep),
                            onSave: () => _save(context, controller, review),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Future<void> _save(
    BuildContext context,
    PendingItemsController controller,
    PendingReview review,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final result = await controller.save(review);
    if (!result.done) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.saved.isEmpty
              ? 'pendingItems.discarded'.tr()
              : 'pendingItems.added'.plural(
                  result.saved.length,
                  namedArgs: {'count': '${result.saved.length}'},
                ),
        ),
      ),
    );
    if (controller.reviewsFor(review.userId).isEmpty && navigator.canPop()) {
      navigator.pop();
    }
  }
}
