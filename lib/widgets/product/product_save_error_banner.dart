import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';

/// Inline error shown inside the product form's dialog or sheet.
class ProductSaveErrorBanner extends StatelessWidget {
  const ProductSaveErrorBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Material3Config.spacing8),
      child: Semantics(
        liveRegion: true,
        container: true,
        child: Container(
          key: const ValueKey('product-save-error'),
          padding: const EdgeInsets.all(Material3Config.spacing12),
          decoration: BoxDecoration(
            color: colors.errorContainer,
            borderRadius: BorderRadius.circular(Material3Config.radiusSmall),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.error_outline,
                  color: colors.onErrorContainer,
                ),
              ),
              const SizedBox(width: Material3Config.spacing8),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
