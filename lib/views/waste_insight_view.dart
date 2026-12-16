import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/adaptive_layout.dart';
import '../constants/material3_config.dart';
import '../interfaces/i_auth_service.dart';
import '../models/waste_insight.dart';
import '../service_locator.dart';
import '../services/insights/insight_generator.dart';
import '../utils/startup_loader.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/common/retry_scaffold.dart';
import '../widgets/insights/waste_summary.dart';
import '../widgets/insights/weekly_waste_bars.dart';

/// The waste insight with its weekly history.
class WasteInsightView extends StatefulWidget {
  const WasteInsightView({super.key});

  @override
  State<WasteInsightView> createState() => _WasteInsightViewState();
}

class _WasteInsightViewState extends State<WasteInsightView> {
  late final InsightGenerator<WasteInsight> _generator =
      getIt<InsightGenerator<WasteInsight>>();

  WasteInsight _insight = const WasteInsight();

  Future<void> _load() async {
    final userId = getIt<IAuthService>().getUserId();
    if (userId == null) return;
    final insight = await _generator.generate(userId);
    if (mounted) setState(() => _insight = insight);
  }

  @override
  Widget build(BuildContext context) {
    return RetryScaffold(
      appBar: AppBar(
        title: Text('waste.title'.tr()),
        automaticallyImplyLeading: !AppBreadcrumbs.handlesBack(context),
      ),
      onRefresh: _load,
      onFirstLoad: () {
        if (getIt.isRegistered<StartupLoaderGate>()) {
          getIt<StartupLoaderGate>().ready();
        }
      },
      isBodyScrollable: !_insight.isEmpty,
      body: _insight.isEmpty
          ? EmptyStateWidget(
              icon: Icons.eco_outlined,
              title: 'waste.emptyTitle'.tr(),
              subtitle: 'waste.emptyBody'.tr(),
            )
          : ListView(
              padding: const EdgeInsets.all(Material3Config.spacing16),
              children: [
                ContentConstraint(
                  maxWidth: AdaptiveLayout.pageMaxWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      WasteSummary(insight: _insight),
                      const SizedBox(height: Material3Config.spacing24),
                      Semantics(
                        header: true,
                        child: Text(
                          'waste.weekly'.tr(),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      WeeklyWasteBars(weeks: _insight.weeks),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
