import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Material icon for a stored custom-mode icon key.
IconData customModeIcon(String key) => switch (key) {
  'ac_unit' => Icons.ac_unit,
  'kitchen' => Icons.kitchen,
  'shopping_cart' => Icons.shopping_cart,
  'star_outline' => Icons.star_outline,
  _ => Icons.star_outline,
};

/// Localized label for a stored custom-mode icon key.
String customModeIconLabel(String key) => switch (key) {
  'ac_unit' => 'settings.modeSwitcher.icons.ac_unit'.tr(),
  'kitchen' => 'settings.modeSwitcher.icons.kitchen'.tr(),
  'shopping_cart' => 'settings.modeSwitcher.icons.shopping_cart'.tr(),
  _ => 'settings.modeSwitcher.icons.star_outline'.tr(),
};

/// Localized label for a stored custom-mode sort key.
String customModeSortLabel(String sort) => switch (sort) {
  'expiry' => 'settings.modeSwitcher.sorts.expiry'.tr(),
  'name' => 'settings.modeSwitcher.sorts.name'.tr(),
  _ => 'settings.modeSwitcher.sorts.original'.tr(),
};
