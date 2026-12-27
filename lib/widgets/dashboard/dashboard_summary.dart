import 'package:easy_localization/easy_localization.dart';

import '../../models/stocked_product.dart';

/// Concrete dashboard subtitle citing items, dates, stores, and counts.
String dashboardSummary({
  required bool readOnly,
  required bool emptyAccount,
  required List<StockedProduct> expired,
  required List<StockedProduct> expiringSoon,
  required List<StockedProduct> stocked,
  required int productCount,
  required int shoppingItemCount,
  required bool shoppingOn,
}) {
  if (readOnly) {
    if (emptyAccount || productCount == 0) {
      return 'dashboard.summaryEmptyAllOff'.tr();
    }
    return 'dashboard.summaryReadOnly'.tr(
      namedArgs: {'count': '$productCount'},
    );
  }
  if (emptyAccount) {
    return 'dashboard.summaryEmptyFirstRun'.tr();
  }

  final parts = <String>[];
  if (expired.isNotEmpty) {
    parts.add(
      'dashboard.summaryExpiredItem'.tr(
        namedArgs: {'name': expired.first.name},
      ),
    );
  }
  if (expiringSoon.isNotEmpty) {
    final item = expiringSoon.first;
    final days = item.daysUntilFirstExpiry(expired: false) ?? 0;
    parts.add(switch (days) {
      0 => 'dashboard.summaryTodayItem'.tr(namedArgs: {'name': item.name}),
      1 => 'dashboard.summaryTomorrowItem'.tr(namedArgs: {'name': item.name}),
      _ => 'dashboard.summaryExpiringItem'.tr(
        namedArgs: {'name': item.name, 'days': '$days'},
      ),
    });
  }
  if (shoppingOn && shoppingItemCount > 0) {
    parts.add(
      'dashboard.summaryToBuy'.tr(namedArgs: {'count': '$shoppingItemCount'}),
    );
  }
  if (parts.isEmpty) {
    parts.add(
      'dashboard.summaryProducts'.tr(namedArgs: {'count': '$productCount'}),
    );
    final store = _storeHint(stocked);
    if (store != null) {
      parts.add(store);
    }
  }
  return parts.join(' · ');
}

String? _storeHint(List<StockedProduct> stocked) {
  for (final product in stocked) {
    final store = product.product.store?.name;
    if (store != null && store.isNotEmpty) return store;
  }
  return null;
}

/// Location or store line for a stored product row.
String storedItemDetail(StockedProduct product) {
  final parts = <String>[
    if (product.quantity > 0) '${product.quantity}',
    if (product.description.trim().isNotEmpty) product.description.trim(),
    if (product.product.store?.name case final store?
        when store.trim().isNotEmpty)
      store.trim(),
    ...product.tags.where((tag) => tag.trim().isNotEmpty).take(1),
  ];
  return parts.join(' · ');
}
