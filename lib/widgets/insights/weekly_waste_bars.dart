import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../models/waste_insight.dart';
import 'usage_bar.dart';

/// Used and thrown-away units per week, newest first, on one shared scale.
class WeeklyWasteBars extends StatelessWidget {
  final List<WeekUsage> weeks;

  const WeeklyWasteBars({super.key, required this.weeks});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final dateFormat = DateFormat.MMMd(context.locale.toString());
    final largest = weeks.fold(
      1,
      (largest, week) =>
          math.max(largest, math.max(week.totals.used, week.totals.discarded)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (:start, :totals) in weeks.reversed)
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(top: Material3Config.spacing12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'waste.weekFrom'.tr(
                      namedArgs: {'date': dateFormat.format(start)},
                    ),
                    style: theme.textTheme.labelMedium,
                  ),
                  UsageBar(
                    label: 'waste.used'.tr(),
                    value: totals.used,
                    largest: largest,
                    color: colorScheme.primary,
                  ),
                  UsageBar(
                    label: 'waste.thrownAway'.tr(),
                    value: totals.discarded,
                    largest: largest,
                    color: colorScheme.error,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
