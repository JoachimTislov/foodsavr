import 'package:flutter/material.dart';

/// Reusable widget for displaying a single detail item with icon, label and value
class ProductDetailItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final int valueMaxLines;
  final Widget? valueTrailing;

  const ProductDetailItem({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.valueMaxLines = 1,
    this.valueTrailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, size: 24, color: colorScheme.onPrimaryContainer),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      value,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: valueMaxLines,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (valueTrailing != null) ...[
                    const SizedBox(width: 6),
                    valueTrailing!,
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
