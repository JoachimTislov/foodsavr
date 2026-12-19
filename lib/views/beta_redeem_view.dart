import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../injection.dart';
import '../services/beta_access_service.dart';

/// Redeems a single-use beta invite (#863 follow-up). The invite link is
/// `/beta/redeem?invite=<id>`; one invite grants exactly one user the
/// invite's feature group — enforced by the Firestore rules, not by this
/// screen. After a successful redemption the user continues to the
/// feature's entry point (today: the catalog enrichment jobs screen).
class BetaRedeemView extends StatefulWidget {
  const BetaRedeemView({super.key, this.inviteId});

  final String? inviteId;

  @override
  State<BetaRedeemView> createState() => _BetaRedeemViewState();
}

class _BetaRedeemViewState extends State<BetaRedeemView> {
  bool _running = false;
  String? _error;
  bool _granted = false;

  Future<void> _redeem() async {
    final inviteId = widget.inviteId;
    if (inviteId == null || inviteId.isEmpty) return;
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      await getIt<BetaAccessService>().redeemInvite(inviteId);
      if (mounted) setState(() => _granted = true);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inviteId = widget.inviteId;
    return Scaffold(
      appBar: AppBar(title: const Text('Beta access')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Redeem beta invite', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  inviteId == null || inviteId.isEmpty
                      ? 'This link is missing its invite id.'
                      : 'Invite: $inviteId',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 24),
                if (!_granted)
                  FilledButton(
                    onPressed: _running || inviteId == null || inviteId.isEmpty
                        ? null
                        : _redeem,
                    child: Text(_running ? 'Redeeming…' : 'Redeem invite'),
                  )
                else ...[
                  const Icon(Icons.check_circle_outline, size: 32),
                  const SizedBox(height: 8),
                  const Text('Access granted.'),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => context.go('/dashboard/catalog-jobs'),
                    child: const Text('Open catalog jobs'),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Redeem failed: $_error',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
