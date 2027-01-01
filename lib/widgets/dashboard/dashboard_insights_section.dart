import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../contracts/ids.dart';
import '../../constants/material3_config.dart';
import '../../domains/suggestions/api.dart';
import '../../models/dashboard_insights.dart';
import '../../models/waste_insight.dart';
import '../../services/camera_capability.dart';
import '../../services/feature_module_registry.dart';
import '../../utils/dashboard_actions.dart';
import '../common/refresh_on_return.dart';
import '../insights/waste_insight_card.dart';
import '../../platform/feature_modules/feature_module_scope.dart';
import 'insight_tile.dart';

/// Compact statistics about the user's products, expiries, shopping lists and
/// receipts. A statistic without data offers the action that would produce it,
/// which the quick actions then omit. A zero figure is left out.
class DashboardInsightsSection extends StatefulWidget {
  final DashboardInsights insights;

  /// Null leaves the waste card out.
  final WasteInsight? waste;

  /// The suggestions domain's read; when it is missing, or has no user, the
  /// suggestions strip stays out and the layout is unchanged.
  final SuggestionsApi? suggestionsApi;

  /// The owner the suggestions and the insights belong to.
  final String? userId;

  /// Reloads the dashboard after an action changed the user's data.
  final Future<void> Function() onChanged;

  final DashboardActions actions;
  final CameraCapability camera;

  /// A notice that belongs to this section, such as the estimated-date count.
  /// Null leaves the section as statistics only.
  final Widget? banner;

  /// The use-first path (a registered expiry, or the less-waste ask). The
  /// shopping-suggestion strip is not the lead on this path.
  final bool useFirst;

  const DashboardInsightsSection({
    super.key,
    required this.actions,
    required this.camera,
    required this.insights,
    this.waste,
    this.suggestionsApi,
    this.userId,
    required this.onChanged,
    this.banner,
    this.useFirst = false,
  });

  @override
  State<DashboardInsightsSection> createState() =>
      _DashboardInsightsSectionState();
}

class _DashboardInsightsSectionState extends State<DashboardInsightsSection> {
  /// Null while the camera is still being detected.
  bool? _hasCamera;

  /// The suggestions shown in the strip; null or empty hides the strip.
  List<ShoppingSuggestion>? _suggestions;

  @override
  void initState() {
    super.initState();
    _detectCamera();
    _loadSuggestions();
  }

  @override
  void didUpdateWidget(covariant DashboardInsightsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.useFirst && !widget.useFirst) {
      _loadSuggestions();
    }
  }

  Future<void> _detectCamera() async {
    final hasCamera = await widget.camera.canScanReceipts();
    if (mounted && hasCamera != _hasCamera) {
      setState(() => _hasCamera = hasCamera);
    }
  }

  /// Loads the shopping suggestions; every failure keeps the strip hidden, so
  /// the dashboard never breaks on the derived cache.
  Future<void> _loadSuggestions() async {
    if (widget.useFirst) return;
    final api = widget.suggestionsApi;
    final userId = widget.userId;
    if (api == null || userId == null) return;
    try {
      final suggestions = await api.getShoppingSuggestions(OwnerId(userId));
      if (mounted) setState(() => _suggestions = suggestions);
    } catch (_) {
      if (mounted) setState(() => _suggestions = null);
    }
  }

  Future<void> _run(DashboardAction action) async {
    if (await widget.actions.run(context, action)) {
      await widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final insights = widget.insights;
    final textTheme = Theme.of(context).textTheme;
    final waste = widget.waste;
    final suggestions = _suggestions;

    return RefreshOnReturn(
      onReturn: () async {
        await _detectCamera();
        await _loadSuggestions();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'dashboard.insights'.tr(),
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          if (widget.banner case final banner?) ...[
            const SizedBox(height: Material3Config.spacing8),
            banner,
          ],
          const SizedBox(height: Material3Config.spacing8),
          _TileGrid(
            children: [
              if (insights.productCount > 0 &&
                  FeatureModuleScope.showsUi(
                    context,
                    FeatureModuleIds.inventory,
                  ))
                InsightTile(
                  icon: Icons.inventory_2_outlined,
                  label: 'dashboard.insightProducts'.tr(),
                  value: '${insights.productCount}',
                  onTap: () => context.go('/dashboard/my-products'),
                )
              else if (FeatureModuleScope.offersUi(
                context,
                FeatureModuleIds.inventory,
              ))
                InsightTile(
                  icon: Icons.inventory_2_outlined,
                  label: 'dashboard.insightProducts'.tr(),
                  actionLabel: 'product.add'.tr(),
                  onTap: () => _run(DashboardAction.addProduct),
                ),
              if (insights.hasExpiries &&
                  FeatureModuleScope.offersUi(
                    context,
                    FeatureModuleIds.basicInsights,
                  ) &&
                  FeatureModuleScope.offersUi(
                    context,
                    FeatureModuleIds.expiryTracking,
                  )) ...[
                if (insights.expiringSoonCount > 0)
                  InsightTile(
                    icon: Icons.schedule,
                    label: 'dashboard.expiringSoon'.tr(),
                    value: '${insights.expiringSoonCount}',
                    onTap: () => context.go(
                      '/dashboard/my-products?status=expiring&sort=expiry',
                    ),
                  ),
                if (insights.expiredCount > 0)
                  InsightTile(
                    icon: Icons.error_outline,
                    label: 'dashboard.expired'.tr(),
                    value: '${insights.expiredCount}',
                    onTap: () => context.go(
                      '/dashboard/my-products?status=expired&sort=expiry',
                    ),
                  ),
              ] else if (!insights.hasExpiries &&
                  FeatureModuleScope.offersUi(
                    context,
                    FeatureModuleIds.expiryTracking,
                  ))
                InsightTile(
                  icon: Icons.schedule,
                  label: 'dashboard.expiringSoon'.tr(),
                  actionLabel: 'product.add_expiry'.tr(),
                  onTap: () => _run(DashboardAction.addExpiry),
                ),
              if (FeatureModuleScope.offersUi(
                context,
                FeatureModuleIds.shoppingLists,
              )) ...[
                if (insights.shoppingListItemCount > 0)
                  InsightTile(
                    icon: Icons.shopping_cart_outlined,
                    label: 'dashboard.insightShoppingItems'.tr(),
                    value: '${insights.shoppingListItemCount}',
                    onTap: () => context.go('/shopping-lists'),
                  )
                else if (insights.shoppingListCount == 0)
                  InsightTile(
                    icon: Icons.shopping_cart_outlined,
                    label: 'dashboard.insightShoppingItems'.tr(),
                    actionLabel: 'dashboard.createShoppingList'.tr(),
                    onTap: () => _run(DashboardAction.createShoppingList),
                  ),
              ],
              if (insights.receiptCount > 0 &&
                  FeatureModuleScope.offersUi(
                    context,
                    FeatureModuleIds.receiptScan,
                  ))
                InsightTile(
                  icon: Icons.receipt_long,
                  label: 'dashboard.insightReceipts'.tr(),
                  value: '${insights.receiptCount}',
                  detail: insights.recentReceiptItemCount == 0
                      ? null
                      : 'dashboard.insightReceiptsRecent'.plural(
                          insights.recentReceiptItemCount,
                          name: 'count',
                          namedArgs: {
                            'days': '${DashboardInsights.recentReceiptDays}',
                          },
                        ),
                  onTap: () => context.go('/dashboard/receipts'),
                )
              // Without a camera the tile would only offer an impossible
              // scan, so it stays hidden (#1251).
              else if (FeatureModuleScope.offersUi(
                    context,
                    FeatureModuleIds.receiptScan,
                  ) &&
                  _hasCamera != false)
                InsightTile(
                  icon: Icons.receipt_long,
                  label: 'dashboard.insightReceipts'.tr(),
                  actionLabel: 'receipt.scanShort'.tr(),
                  onTap: _hasCamera == true
                      ? () => _run(DashboardAction.scanReceipt)
                      : null,
                ),
            ],
          ),
          if (waste != null &&
              FeatureModuleScope.offersUi(
                context,
                FeatureModuleIds.basicInsights,
              )) ...[
            const SizedBox(height: Material3Config.spacing8),
            WasteInsightCard(
              insight: waste,
              onTap: () => context.go('/dashboard/waste'),
            ),
          ],
          if (!widget.useFirst &&
              FeatureModuleScope.isEnabled(
                context,
                FeatureModuleIds.autoShoppingList,
              ) &&
              suggestions != null &&
              suggestions.isNotEmpty) ...[
            const SizedBox(height: Material3Config.spacing8),
            _SuggestionsCard(suggestions: suggestions),
          ],
        ],
      ),
    );
  }
}

/// A compact strip of the products the owner is nudged to buy next.
class _SuggestionsCard extends StatelessWidget {
  const _SuggestionsCard({required this.suggestions});

  final List<ShoppingSuggestion> suggestions;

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
      child: Padding(
        padding: const EdgeInsets.all(Material3Config.spacing12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'dashboard.suggestionsTitle'.tr(),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: Material3Config.spacing4),
            Wrap(
              spacing: Material3Config.spacing8,
              runSpacing: Material3Config.spacing8,
              children: [
                for (final suggestion in suggestions)
                  Chip(
                    avatar: const Icon(
                      Icons.shopping_basket_outlined,
                      size: 16,
                    ),
                    label: Text(
                      '${suggestion.product.name} ×${suggestion.suggestedQuantity}', // l10n-ignore
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Lays the tiles out in equal columns, at least two, so they stay low.
class _TileGrid extends StatelessWidget {
  final List<Widget> children;

  const _TileGrid({required this.children});

  @override
  Widget build(BuildContext context) {
    const gap = Material3Config.spacing8;
    if (children.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final fitted =
            (constraints.maxWidth + gap) ~/ (InsightTile.minWidth + gap);
        final columns = children.length < 2
            ? children.length
            : fitted.clamp(2, children.length);
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}
