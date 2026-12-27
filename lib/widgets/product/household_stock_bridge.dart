import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Household stock status on a catalog product, with a link to the personal
/// product when the household already owns it.
class HouseholdStockBridge extends StatelessWidget {
  const HouseholdStockBridge({
    super.key,
    required this.quantity,
    this.location,
    this.detail,
    this.onOpenPersonal,
  });

  final int quantity;
  final String? location;
  final String? detail;
  final VoidCallback? onOpenPersonal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final owned = quantity > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'catalog.product.household'.tr(),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        if (!owned)
          Text(
            'catalog.product.notOwned'.tr(),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else
          Card(
            child: ListTile(
              onTap: onOpenPersonal,
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(
                location == null || location!.isEmpty
                    ? 'catalog.product.ownedNoLocation'.tr(
                        namedArgs: {'count': '$quantity'},
                      )
                    : 'catalog.product.owned'.tr(
                        namedArgs: {
                          'count': '$quantity',
                          'location': location!,
                        },
                      ),
              ),
              subtitle: Text(
                [
                  if (detail != null && detail!.isNotEmpty) detail!,
                  'catalog.product.openPersonal'.tr(),
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
            ),
          ),
      ],
    );
  }
}
