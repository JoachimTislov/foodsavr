import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../models/stocked_product.dart';
import '../../app/route_intents.dart';
import '../../contracts/contracts.dart';
import '../product/stock_actions.dart';
import 'expiring_item_card.dart';

/// In-window products as a use-first nudge, soonest first. Renders nothing
/// when [products] is empty: the insight tiles already report the count and
/// offer to register an expiry. The list never adds items to a shopping list.
class ExpiringSoonSection extends StatelessWidget {
  final List<StockedProduct> products;

  final StockActions stockActions;

  /// Called after stock was used, thrown away or restored.
  final VoidCallback onChanged;

  /// Opens a product's detail from the composition shell.
  final IntentRoutes routes;

  /// Whether the header's open-all button is shown. The standalone expiry
  /// surface (#1158) hides it: it already lists every expiring item.
  final bool showOpenAll;

  const ExpiringSoonSection({
    super.key,
    required this.products,
    required this.stockActions,
    required this.onChanged,
    required this.routes,
    this.showOpenAll = true,
  });

  @override
  Widget build(BuildContext context) {
    if (products.isEmpty) return const SizedBox.shrink();
    final ordered = [...products]..sort(_soonestFirst);
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'dashboard.expiringSoonTitle'.tr(),
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Text('${ordered.length}', style: textTheme.labelLarge),
            if (showOpenAll)
              TextButton(
                onPressed: () => GoRouter.maybeOf(
                  context,
                )?.go('/dashboard/my-products?status=expiring&sort=expiry'),
                child: Text('dashboard.openExpiry'.tr()),
              ),
          ],
        ),
        const SizedBox(height: 8),
        for (int i = 0; i < ordered.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          StockActionGestures(
            actions: stockActions,
            product: ordered[i],
            onChanged: onChanged,
            child: ExpiringItemCard(
              product: ordered[i],
              onTap: () => routes.open<void>(
                context,
                ProductIntent(ordered[i].snapshot),
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

int _soonestFirst(StockedProduct a, StockedProduct b) {
  int rank(StockedProduct product) =>
      product.daysUntilFirstExpiry(expired: false) ?? 1 << 30;
  return rank(a).compareTo(rank(b));
}
