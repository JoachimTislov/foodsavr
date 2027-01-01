import 'package:clock/clock.dart';

import '../constants/preferences_config.dart';
import '../constants/stock_status.dart';
import '../contracts/product_snapshot.dart';
import 'expiry_entry.dart';
import 'product_model.dart';

/// A product row whose quantity and expiry were copied from inventory.
///
/// Screens read this. Nothing writes it back onto a `products` document:
/// units per date live on inventory batches.
class StockedProduct {
  const StockedProduct({
    required this.product,
    this.expiries = const [],
    this.nonExpiringQuantity = 0,
  });

  final Product product;
  final List<ExpiryEntry> expiries;

  /// Units with no expiry date.
  final int nonExpiringQuantity;

  String get id => product.id;
  String get name => product.name;
  String get description => product.description;
  String get userId => product.userId;
  String? get category => product.category;
  String? get imageUrl => product.imageUrl;
  String? get barcode => product.barcode;
  bool get isGlobal => product.isGlobal;
  String get registryType => product.registryType;
  String? get mappedFromProductId => product.mappedFromProductId;
  List<String> get tags => product.tags;
  ProductSnapshot get snapshot => product.snapshot;

  int get quantity =>
      nonExpiringQuantity +
      expiries.fold(0, (sum, entry) => sum + entry.quantity);

  DateTime? get soonestExpirationDate {
    if (expiries.isEmpty) return null;
    return expiries
        .map((e) => e.expirationDate)
        .reduce((a, b) => a.isBefore(b) ? a : b);
  }

  /// Whether the soonest expiration date comes solely from estimated batches.
  ///
  /// When a confirmed batch shares the soonest expiration date, returns false.
  bool get soonestExpirationIsEstimated {
    final soonest = soonestExpirationDate;
    if (soonest == null) return false;
    final soonestEntries = expiries.where(
      (e) => e.expirationDate.isAtSameMomentAs(soonest),
    );
    return soonestEntries.isNotEmpty &&
        soonestEntries.every((e) => e.estimated);
  }

  /// Whether any quantity expired before the calendar day of [now], which
  /// defaults to the current [clock] time.
  bool isExpiredAt([DateTime? now]) => expiries.any((e) => e.isExpiredAt(now));

  /// Whether any quantity expires on the calendar day of [now].
  bool isExpiringTodayAt([DateTime? now]) =>
      expiries.any((e) => e.isExpiringTodayAt(now));

  bool get isExpired => isExpiredAt();

  bool get isExpiringToday => isExpiringTodayAt();

  bool get isExpiringSoon =>
      isExpiringSoonWithin(PreferencesConfig.defaultExpiringSoonDays);

  /// Whether any quantity expires within 1 to [days] days (today excluded).
  bool isExpiringSoonWithin(int days, {DateTime? now}) {
    return expiries.any((e) {
      final remaining = e.daysUntilExpirationAt(now);
      return remaining > 0 && remaining <= days;
    });
  }

  /// Days to the oldest expired entry or the nearest non-expired entry.
  int? daysUntilFirstExpiry({required bool expired, DateTime? now}) {
    int? first;
    for (final entry in expiries) {
      final days = entry.daysUntilExpirationAt(now);
      if ((days < 0) == expired && (first == null || days < first)) {
        first = days;
      }
    }
    return first;
  }

  /// Soonest days until expiration from [now], negative if expired.
  int? daysUntilExpirationAt([DateTime? now]) {
    if (expiries.isEmpty) return null;
    return expiries
        .map((e) => e.daysUntilExpirationAt(now))
        .reduce((a, b) => a < b ? a : b);
  }

  int? get daysUntilExpiration => daysUntilExpirationAt();

  ProductStatus get status =>
      statusWithin(PreferencesConfig.defaultExpiringSoonDays);

  /// Status using an expiring-soon window of [expiringSoonDays] days.
  ProductStatus statusWithin(int expiringSoonDays, {DateTime? now}) {
    final current = now ?? clock.now();
    if (isExpiredAt(current)) return ProductStatus.expired;
    if (isExpiringTodayAt(current) ||
        isExpiringSoonWithin(expiringSoonDays, now: current)) {
      return ProductStatus.expiringSoon;
    }
    return ProductStatus.fresh;
  }

  StockedProduct copyWith({
    Product? product,
    List<ExpiryEntry>? expiries,
    int? nonExpiringQuantity,
  }) => StockedProduct(
    product: product ?? this.product,
    expiries: expiries ?? this.expiries,
    nonExpiringQuantity: nonExpiringQuantity ?? this.nonExpiringQuantity,
  );
}
