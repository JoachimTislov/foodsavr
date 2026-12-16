import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Subtle non-prefix visual cue shown beside an estimated expiry date (#681).
///
/// Complies with UI guidelines rule 12 (no "Estimated:" / "Anslått:" text
/// prefix) and rule 1 (single tooltip label on an icon-only control).
class EstimatedExpiryIndicator extends StatelessWidget {
  const EstimatedExpiryIndicator({super.key, this.size = 14, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'batchExpiry.estimatedTooltip'.tr(),
      child: Icon(
        Icons.auto_awesome_outlined,
        size: size,
        color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}
