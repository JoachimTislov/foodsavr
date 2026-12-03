import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../constants/product_categories.dart';
import '../../models/waste_insight.dart';

/// The current period's figures, trend and most discarded categories.
class WasteSummary extends StatelessWidget {
  final WasteInsight insight;

  const WasteSummary({super.key, required this.insight});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final muted = textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final days = {'days': '${WasteInsight.periodDays}'};
    final ratio = insight.current.wasteRatio;
    final trend = insight.trendPoints;
    final figures = {
      'waste.used'.tr(): '${insight.current.used}',
      'waste.thrownAway'.tr(): '${insight.current.discarded}',
      'waste.ratio'.tr(): ratio == null ? '–' : '${(ratio * 100).round()} %',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('waste.period'.tr(namedArgs: days), style: muted),
        const SizedBox(height: Material3Config.spacing4),
        Wrap(
          spacing: Material3Config.spacing24,
          runSpacing: Material3Config.spacing8,
          children: [
            for (final MapEntry(:key, :value) in figures.entries)
              MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(key, style: muted),
                  ],
                ),
              ),
          ],
        ),
        if (trend != null) ...[
          const SizedBox(height: Material3Config.spacing8),
          Text(switch (trend) {
            > 0 => 'waste.trendUp'.plural(
              trend,
              name: 'count',
              namedArgs: days,
            ),
            < 0 => 'waste.trendDown'.plural(
              -trend,
              name: 'count',
              namedArgs: days,
            ),
            _ => 'waste.trendSame'.tr(namedArgs: days),
          }, style: textTheme.bodySmall),
        ],
        if (insight.topDiscarded.isNotEmpty) ...[
          const SizedBox(height: Material3Config.spacing8),
          Text('waste.topCategories'.tr(), style: muted),
          for (final (:category, :quantity) in insight.topDiscarded)
            Text(
              '${_categoryName(category)}: $quantity',
              style: textTheme.bodyMedium,
            ),
        ],
      ],
    );
  }

  String _categoryName(String? category) => category == null
      ? 'waste.uncategorized'.tr()
      : ProductCategory.label(category);
}
