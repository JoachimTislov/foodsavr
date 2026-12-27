import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/product_categories.dart';
import '../../domains/catalog/api.dart';

/// Read-only shared GTIN facts for a catalog product.
class CatalogFactsList extends StatelessWidget {
  const CatalogFactsList({super.key, required this.entry});

  final CatalogEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final facts = <(String, String)>[
      if (entry.barcode != null && entry.barcode!.isNotEmpty)
        ('catalog.product.gtin'.tr(), entry.barcode!),
      if (_brandPackaging(entry) case final packaging?)
        ('catalog.product.brandPackaging'.tr(), packaging),
      if (entry.category != null && entry.category!.isNotEmpty)
        (
          'catalog.product.category'.tr(),
          ProductCategory.label(entry.category!),
        ),
      if (entry.defaultShelfLifeDays != null)
        (
          'catalog.product.shelfLife'.tr(),
          'catalog.product.shelfLifeDays'.tr(
            namedArgs: {'days': '${entry.defaultShelfLifeDays}'},
          ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'catalog.product.facts'.tr(),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          'catalog.product.factsSubtitle'.tr(),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        for (final fact in facts) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(fact.$1)),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    fact.$2,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
        ],
        if (entry.source != null && entry.source!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'catalog.product.source'.tr(
                    namedArgs: {'source': entry.source!},
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  static String? _brandPackaging(CatalogEntry entry) {
    final parts = [
      if (entry.brand != null && entry.brand!.isNotEmpty) entry.brand!,
      if (entry.unit != null && entry.unit!.isNotEmpty) entry.unit!,
    ];
    if (parts.isEmpty) return null;
    return parts.join(' · ');
  }
}
