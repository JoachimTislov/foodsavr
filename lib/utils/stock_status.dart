import '../constants/stock_status.dart';
import '../domains/inventory/api.dart';

/// Calendar days from [now] to [expiryDate], negative once expired, and
/// null when the batch is undated.
///
/// Days are compared in UTC so a daylight-saving change between today and
/// the expiry cannot shorten the difference by an hour.
int? daysUntilExpiry(DateTime? expiryDate, [DateTime? now]) {
  final date = expiryDate;
  if (date == null) return null;
  final current = now ?? DateTime.now();
  final today = DateTime.utc(current.year, current.month, current.day);
  final expiry = DateTime.utc(date.year, date.month, date.day);
  return expiry.difference(today).inDays;
}

/// The expiry status of one inventory [entry] within [expiringSoonDays].
ProductStatus stockStatusOf(
  InventoryEntry entry, {
  required int expiringSoonDays,
  DateTime? now,
}) {
  final days = daysUntilExpiry(entry.expiryDate, now);
  if (days == null) return ProductStatus.fresh;
  if (days < 0) return ProductStatus.expired;
  return days <= expiringSoonDays
      ? ProductStatus.expiringSoon
      : ProductStatus.fresh;
}
