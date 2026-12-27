import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../contracts/ids.dart';
import '../domains/catalog/api.dart';
import '../interfaces/i_auth_service.dart';
import '../service_locator.dart';
import '../utils/in_flight_guard.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/content_constraint.dart';

/// Admin queue of unpublished global-registry candidates (#758).
class CatalogReviewQueueView extends StatefulWidget {
  const CatalogReviewQueueView({super.key, this.catalog, this.viewer});

  final CatalogApi? catalog;
  final OwnerId? viewer;

  @override
  State<CatalogReviewQueueView> createState() => _CatalogReviewQueueViewState();
}

class _CatalogReviewQueueViewState extends State<CatalogReviewQueueView> {
  late final CatalogApi _catalog;
  late final OwnerId _viewer;
  final _guard = InFlightGuard();
  List<CatalogCandidate> _queue = const [];
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _catalog = widget.catalog ?? getIt<CatalogApi>();
    _viewer = widget.viewer ?? OwnerId(getIt<IAuthService>().getUserId() ?? '');
    _reload();
  }

  @override
  void dispose() {
    _guard.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final queue = await _catalog.listReviewQueue();
      if (!mounted) return;
      setState(() {
        _queue = queue;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _retry() {
    setState(() {
      _loading = true;
      _error = null;
    });
    _reload();
  }

  Future<void> _review(
    CatalogCandidate candidate, {
    required bool approve,
  }) => _guard.run(() async {
    try {
      final outcome = await _catalog.reviewCandidate(
        candidate.entry.ownerId,
        candidate.id,
        approve: approve,
        reviewer: _viewer,
      );
      if (!mounted) return;
      final message = switch (outcome) {
        GlobalPublicationApproved(:final published) =>
          'catalog.review.approved'.tr(namedArgs: {'name': published.name}),
        GlobalPublicationPendingReview() => 'catalog.review.pendingKept'.tr(),
        GlobalPublicationDuplicateFound(:final providerId) =>
          'catalog.review.duplicate'.tr(namedArgs: {'provider': providerId}),
        GlobalPublicationVerificationUnavailable() =>
          'catalog.review.verificationUnavailable'.tr(),
        GlobalPublicationRejected() => 'catalog.review.rejected'.tr(
          namedArgs: {'name': candidate.entry.name},
        ),
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      await _reload();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('common.somethingWentWrong'.tr())));
    }
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !AppBreadcrumbs.handlesBack(context),
        title: Text('catalog.review.title'.tr()),
      ),
      body: ContentConstraint(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'common.error_loading_data'.tr(),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _retry,
                        icon: const Icon(Icons.refresh),
                        label: Text('common.tryAgain'.tr()),
                      ),
                    ],
                  ),
                ),
              )
            : _queue.isEmpty
            ? Center(child: Text('catalog.review.empty'.tr()))
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: _queue.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final candidate = _queue[index];
                  return _CandidateCard(
                    candidate: candidate,
                    onApprove: () => _review(candidate, approve: true),
                    onReject: () => _review(candidate, approve: false),
                  );
                },
              ),
      ),
    );
  }
}

class _CandidateCard extends StatelessWidget {
  const _CandidateCard({
    required this.candidate,
    required this.onApprove,
    required this.onReject,
  });

  final CatalogCandidate candidate;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = candidate.entry;
    final unverified = candidate.status == CatalogCandidateStatus.unverified;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(entry.name, style: theme.textTheme.titleMedium),
            if (entry.barcode != null) ...[
              const SizedBox(height: 4),
              Text(
                entry.barcode!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              unverified
                  ? 'catalog.review.unverified'.tr()
                  : 'catalog.review.pending'.tr(),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                OutlinedButton(
                  onPressed: onReject,
                  child: Text('catalog.review.reject'.tr()),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: onApprove,
                  child: Text('catalog.review.approve'.tr()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
