import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../utils/app_theme.dart';

/// One compact dashboard statistic. With a [value] it reads as a figure; with
/// an [actionLabel] instead, it offers the action that would produce the data.
/// A null [onTap] renders the tile inert; [note] then says why.
class InsightTile extends StatelessWidget {
  /// The narrowest column the tiles are laid out in.
  static const double minWidth = AppSizes.tileMinWidth;

  final IconData icon;
  final String label;
  final String? value;
  final String? detail;
  final String? actionLabel;
  final String? note;
  final VoidCallback? onTap;

  const InsightTile({
    super.key,
    required this.icon,
    required this.label,
    this.value,
    this.detail,
    this.actionLabel,
    this.note,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final action = actionLabel;
    final enabled = onTap != null;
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
        onTap: onTap,
        borderRadius: radius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Material3Config.spacing8,
              vertical: Material3Config.spacing6,
            ),
            child: Row(
              children: [
                Icon(icon, size: 18, color: colorScheme.primary),
                const SizedBox(width: Material3Config.spacing8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        spacing: Material3Config.spacing4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (value != null)
                            Text(
                              value!,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          Text(
                            label,
                            style: textTheme.labelMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      if (detail != null)
                        Text(
                          detail!,
                          style: textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (action != null)
                        Text(
                          enabled || note == null ? action : note!,
                          style: textTheme.labelMedium?.copyWith(
                            color: enabled
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
