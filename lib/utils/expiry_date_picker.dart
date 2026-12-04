import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/preferences_config.dart';

/// The date picker for an expiry date. It opens on [initialDate], or just
/// beyond the expiring-soon window of [expiringSoonDays] (the default window
/// when unknown).
Future<DateTime?> pickExpiryDate(
  BuildContext context, {
  DateTime? initialDate,
  int? expiringSoonDays,
}) {
  final soonDays =
      expiringSoonDays ?? PreferencesConfig.defaultExpiringSoonDays;
  final now = DateTime.now();
  final earliest = now.subtract(const Duration(days: 365));
  final latest = now.add(const Duration(days: 365 * 10));
  return showDatePicker(
    context: context,
    helpText: 'product.expiryDateHelp'.tr(),
    initialDate: initialDate ?? now.add(Duration(days: soonDays + 1)),
    firstDate: initialDate != null && initialDate.isBefore(earliest)
        ? initialDate
        : earliest,
    lastDate: initialDate != null && initialDate.isAfter(latest)
        ? initialDate
        : latest,
  );
}
