import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/preferences_config.dart';
import '../../models/product_model.dart';

/// Color, icon and message for a [ProductStatus].
extension ProductStatusStyle on ProductStatus {
  /// Status color for the given color scheme.
  Color getColor(ColorScheme colorScheme) => switch (this) {
    ProductStatus.fresh => colorScheme.primary,
    ProductStatus.expiringSoon => colorScheme.tertiary,
    ProductStatus.expired => colorScheme.error,
  };

  /// Localized status message.
  String getMessage() => switch (this) {
    ProductStatus.fresh => 'product.status_fresh'.tr(),
    ProductStatus.expiringSoon => 'product.status_expires_soon'.tr(),
    ProductStatus.expired => 'product.status_expired'.tr(),
  };

  /// Status icon.
  IconData getIcon() => switch (this) {
    ProductStatus.fresh => Icons.check_circle_outline,
    ProductStatus.expiringSoon => Icons.warning_amber_rounded,
    ProductStatus.expired => Icons.error_outline,
  };
}

/// Display text for a [Product]'s expiry status.
extension ProductStatusText on Product {
  /// A friendly status message for display, as of [now] (default: the
  /// current clock time).
  String getFriendlyStatus({bool compact = false, DateTime? now}) {
    final days = daysUntilExpirationAt(now);
    if (isExpiredAt(now)) {
      return compact
          ? 'product.status_compact_exp'.tr()
          : 'product.status_expired'.tr();
    }
    if (isExpiringTodayAt(now)) return 'product.status_today'.tr();
    if (days != null && days > 0) {
      return 'product.status_days_remaining'.tr(
        namedArgs: {'days': days.toString()},
      );
    }
    return statusWithin(
      PreferencesConfig.defaultExpiringSoonDays,
      now: now,
    ).getMessage();
  }
}

/// Display text for an [ExpiryEntry].
extension ExpiryEntryLabel on ExpiryEntry {
  /// [dateText], marked as an estimate when the date was estimated.
  String label(String dateText) => estimated
      ? 'batchExpiry.estimatedDate'.tr(namedArgs: {'date': dateText})
      : dateText;
}
