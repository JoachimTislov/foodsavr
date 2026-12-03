import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../models/waste_insight.dart';
import 'waste_summary.dart';

/// The dashboard card for used and thrown-away units. Without any recorded
/// action it explains where the data comes from and is not tappable.
class WasteInsightCard extends StatelessWidget {
  final WasteInsight insight;
  final VoidCallback onTap;

  const WasteInsightCard({
    super.key,
    required this.insight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final radius = BorderRadius.circular(Material3Config.radiusLarge);

    return Material(
      color: colorScheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: InkWell(
        onTap: insight.isEmpty ? null : onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.all(Material3Config.spacing12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('waste.title'.tr(), style: theme.textTheme.titleSmall),
              const SizedBox(height: Material3Config.spacing4),
              if (insight.isEmpty) ...[
                Text('waste.emptyTitle'.tr()),
                Text(
                  'waste.emptyBody'.tr(),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ] else
                WasteSummary(insight: insight),
            ],
          ),
        ),
      ),
    );
  }
}
