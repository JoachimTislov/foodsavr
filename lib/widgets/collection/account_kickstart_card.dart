import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';

/// Welcomes an account without collections or products and offers registration.
class AccountKickstartCard extends StatelessWidget {
  final VoidCallback onRegisterOwned;

  /// When false, the register-owned action is omitted.
  final bool offerRegistration;

  final VoidCallback? onScanReceipt;
  final VoidCallback? onAddProduct;
  final VoidCallback? onPasteList;
  final bool offerScan;
  final bool offerAddProduct;
  final bool offerPasteList;

  const AccountKickstartCard({
    super.key,
    required this.onRegisterOwned,
    this.offerRegistration = true,
    this.onScanReceipt,
    this.onAddProduct,
    this.onPasteList,
    this.offerScan = false,
    this.offerAddProduct = false,
    this.offerPasteList = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card.outlined(
      // Keeps the title and message as separate semantics nodes.
      semanticContainer: false,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Material3Config.radiusExtraLarge),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(Material3Config.spacing16),
        child: Row(
          children: [
            Icon(
              Icons.rocket_launch_outlined,
              size: 32,
              color: colorScheme.primary,
            ),
            const SizedBox(width: Material3Config.spacing16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'kickstart.account.title'.tr(),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(height: Material3Config.spacing4),
                  Text(
                    'kickstart.account.message'.tr(),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (offerRegistration)
                    TextButton(
                      onPressed: onRegisterOwned,
                      child: Text('batchExpiry.registerOwned'.tr()),
                    ),
                  Wrap(
                    spacing: Material3Config.spacing8,
                    runSpacing: Material3Config.spacing4,
                    children: [
                      if (offerScan)
                        TextButton(
                          onPressed: onScanReceipt,
                          child: Text('dashboard.kickstartScan'.tr()),
                        ),
                      if (offerAddProduct)
                        TextButton(
                          onPressed: onAddProduct,
                          child: Text('dashboard.kickstartAddProduct'.tr()),
                        ),
                      if (offerPasteList)
                        TextButton(
                          onPressed: onPasteList,
                          child: Text('dashboard.kickstartPasteList'.tr()),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
