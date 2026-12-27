import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../app/route_intents.dart';
import '../../constants/material3_config.dart';
import '../../contracts/contracts.dart';
import '../../models/stocked_product.dart';
import '../product/product_icon.dart';
import 'dashboard_summary.dart';

/// Read-only stored items on the ADR 0008 `My data` floor, with delete.
class DashboardStoredItemsSection extends StatelessWidget {
  const DashboardStoredItemsSection({
    super.key,
    required this.products,
    required this.routes,
    required this.onDelete,
    required this.onOpenSettings,
    this.onChanged,
  });

  final List<StockedProduct> products;
  final IntentRoutes routes;
  final Future<void> Function(StockedProduct product) onDelete;
  final VoidCallback onOpenSettings;
  final Future<void> Function()? onChanged;

  Future<void> _confirmDelete(
    BuildContext context,
    StockedProduct product,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('product.delete'.tr()),
        content: Text(
          'product.deleteConfirmMessage'.tr(namedArgs: {'name': product.name}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('product.delete'.tr()),
          ),
        ],
      ),
    );
    if (confirmed == true) await onDelete(product);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  'dashboard.storedItems'.tr(),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            Text(
              '${products.length}',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            TextButton(
              onPressed: onOpenSettings,
              child: Text('settings.title'.tr()),
            ),
          ],
        ),
        const SizedBox(height: Material3Config.spacing8),
        for (final product in products)
          Padding(
            padding: const EdgeInsets.only(bottom: Material3Config.spacing8),
            child: Material(
              color: theme.colorScheme.surfaceContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  Material3Config.radiusLarge,
                ),
                side: BorderSide(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.4,
                  ),
                ),
              ),
              child: ListTile(
                leading: ProductIcon.fromProduct(product.product, size: 36),
                title: Text(product.name),
                subtitle: storedItemDetail(product).isEmpty
                    ? null
                    : Text(storedItemDetail(product)),
                trailing: IconButton(
                  tooltip: 'product.delete'.tr(),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _confirmDelete(context, product),
                ),
                onTap: () => routes.open<void>(
                  context,
                  ProductIntent(product.snapshot),
                  onChanged: onChanged == null
                      ? null
                      : () {
                          onChanged!();
                        },
                ),
              ),
            ),
          ),
      ],
    );
  }
}
