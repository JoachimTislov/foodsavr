import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../models/stocked_product.dart';
import '../../app/route_intents.dart';
import '../../contracts/contracts.dart';
import '../product/stock_actions.dart';
import 'expiring_item_card.dart';

/// Products expiring within the user's window, soonest first. Renders nothing
/// when [products] is empty: the insight tiles already report the count and
/// offer to register an expiry.
class ExpiringSoonSection extends StatelessWidget {
  final List<StockedProduct> products;

  final StockActions stockActions;

  /// Called after stock was used, thrown away or restored.
  final VoidCallback onChanged;

  /// Opens a product's detail from the composition shell.
  final IntentRoutes routes;

  const ExpiringSoonSection({
    super.key,
    required this.products,
    required this.stockActions,
    required this.onChanged,
    required this.routes,
  });

  @override
  Widget build(BuildContext context) {
    if (products.isEmpty) return const SizedBox.shrink();
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'dashboard.expiringSoon'.tr(),
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        for (int i = 0; i < products.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          StockActionGestures(
            actions: stockActions,
            product: products[i],
            onChanged: onChanged,
            child: ExpiringItemCard(
              product: products[i],
              onTap: () => routes.open<void>(
                context,
                ProductIntent(products[i].snapshot),
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
