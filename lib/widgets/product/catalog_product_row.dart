import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/product_categories.dart';
import '../../domains/catalog/api.dart';
import '../../utils/app_theme.dart';
import 'product_icon.dart';

/// One shared-catalog product on the catalog hub.
class CatalogProductRow extends StatelessWidget {
  const CatalogProductRow({
    super.key,
    required this.entry,
    required this.owned,
    this.onTap,
  });

  final CatalogEntry entry;
  final bool owned;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final category = entry.category == null || entry.category!.isEmpty
        ? null
        : ProductCategory.label(entry.category!);
    final gtin = entry.barcode;
    final meta = switch ((category, gtin)) {
      (final category?, final gtin?) when gtin.isNotEmpty =>
        'catalog.hub.rowMeta'.tr(
          namedArgs: {'category': category, 'gtin': gtin},
        ),
      (final category?, _) => 'catalog.hub.rowMetaNoGtin'.tr(
        namedArgs: {'category': category},
      ),
      (_, final gtin?) when gtin.isNotEmpty => 'catalog.hub.rowGtin'.tr(
        namedArgs: {'gtin': gtin},
      ),
      _ => null,
    };
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        onTap: onTap,
        leading: ProductIcon(
          name: entry.name,
          category: entry.category,
          size: AppSizes.control,
        ),
        title: Text(entry.name),
        subtitle: meta == null ? null : Text(meta),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (owned)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  'catalog.hub.inInventory'.tr(),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}
