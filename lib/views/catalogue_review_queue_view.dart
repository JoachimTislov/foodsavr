import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../contracts/ids.dart';
import '../domains/catalogue/api.dart';
import '../interfaces/i_auth_service.dart';
import '../service_locator.dart';
import '../utils/in_flight_guard.dart';
import '../widgets/common/content_constraint.dart';

/// Admin queue of unpublished global-registry candidates (#758).
class CatalogueReviewQueueView extends StatefulWidget {
  const CatalogueReviewQueueView({super.key, this.catalogue, this.viewer});

  final CatalogueApi? catalogue;
  final OwnerId? viewer;

  @override
  State<CatalogueReviewQueueView> createState() =>
      _CatalogueReviewQueueViewState();
}

class _CatalogueReviewQueueViewState extends State<CatalogueReviewQueueView> {
  late final CatalogueApi _catalogue;
  late final OwnerId _viewer;
  final _guard = InFlightGuard();
  List<CatalogueCandidate> _queue = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _catalogue = widget.catalogue ?? getIt<CatalogueApi>();
    _viewer = widget.viewer ?? OwnerId(getIt<IAuthService>().getUserId() ?? '');
    _reload();
  }

  @override
  void dispose() {
    _guard.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final queue = await _catalogue.listReviewQueue();
    if (!mounted) return;
    setState(() {
      _queue = queue;
      _loading = false;
    });
  }

  Future<void> _review(
    CatalogueCandidate candidate, {
    required bool approve,
  }) => _guard.run(() async {
    final outcome = await _catalogue.reviewCandidate(
      candidate.entry.ownerId,
      candidate.id,
      approve: approve,
      reviewer: _viewer,
    );
    if (!mounted) return;
    final message = switch (outcome) {
      GlobalPublicationApproved(:final published) =>
        'catalogue.review.approved'.tr(namedArgs: {'name': published.name}),
      GlobalPublicationPendingReview() => 'catalogue.review.pendingKept'.tr(),
      GlobalPublicationDuplicateFound(:final providerId) =>
        'catalogue.review.duplicate'.tr(namedArgs: {'provider': providerId}),
      GlobalPublicationVerificationUnavailable() =>
        'catalogue.review.verificationUnavailable'.tr(),
      GlobalPublicationRejected() => 'catalogue.review.rejected'.tr(
        namedArgs: {'name': candidate.entry.name},
      ),
    };
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
    await _reload();
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('catalogue.review.title'.tr())),
      body: ContentConstraint(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _queue.isEmpty
            ? Center(child: Text('catalogue.review.empty'.tr()))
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

  final CatalogueCandidate candidate;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = candidate.entry;
    final unverified = candidate.status == CatalogueCandidateStatus.unverified;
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
                  ? 'catalogue.review.unverified'.tr()
                  : 'catalogue.review.pending'.tr(),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                OutlinedButton(
                  onPressed: onReject,
                  child: Text('catalogue.review.reject'.tr()),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: onApprove,
                  child: Text('catalogue.review.approve'.tr()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
