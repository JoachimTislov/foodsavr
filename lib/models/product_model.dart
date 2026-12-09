import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:core/core.dart';

import '../contracts/ids.dart';
import '../contracts/product_snapshot.dart';
import '../constants/preferences_config.dart';
import '../constants/product_categories.dart';
import 'inventory_command.dart';

part 'product_model.freezed.dart';
part 'product_model.g.dart';

/// Product status based on expiration date. Its color, icon and message live
/// in `widgets/product/product_status_style.dart`.
enum ProductStatus { fresh, expiringSoon, expired }

/// Entry for a specific quantity expiring on a specific date.
///
/// [estimated] and [registeredAt] stay optional so a document written before
/// they existed still reads: confirmed, and with no registration time.
@freezed
abstract class ExpiryEntry with _$ExpiryEntry {
  const ExpiryEntry._();
  const factory ExpiryEntry({
    required int quantity,
    required DateTime expirationDate,

    /// True when [expirationDate] was estimated. Older documents omit it.
    @Default(false) bool estimated,
    @JsonKey(includeIfNull: false) bool? estimatedFromHistory,

    /// When this unit was registered. Older documents omit it.
    DateTime? registeredAt,
  }) = _ExpiryEntry;

  factory ExpiryEntry.fromJson(Map<String, Object?> json) =>
      _$ExpiryEntryFromJson(json);

  Map<String, dynamic> toFirestoreRest() {
    return {
      'mapValue': {
        'fields': {
          'quantity': {'integerValue': quantity.toString()},
          'expirationDate': {'stringValue': expirationDate.toIso8601String()},
          'estimated': {'booleanValue': estimated},
          if (estimatedFromHistory == true)
            'estimatedFromHistory': {'booleanValue': true},
          if (registeredAt case final registered?)
            'registeredAt': {'stringValue': registered.toIso8601String()},
        },
      },
    };
  }

  /// Whether this entry expired before the calendar day of [now], which
  /// defaults to the current [clock] time.
  bool isExpiredAt([DateTime? now]) => daysUntilExpirationAt(now) < 0;

  /// Whether this entry expires on the calendar day of [now].
  bool isExpiringTodayAt([DateTime? now]) => daysUntilExpirationAt(now) == 0;

  /// Calendar days from [now] to the expiry date, negative once expired.
  int daysUntilExpirationAt([DateTime? now]) {
    // Compare calendar days in UTC so a daylight-saving change between today
    // and the expiry date cannot shorten the difference by an hour.
    final current = now ?? clock.now();
    final today = DateTime.utc(current.year, current.month, current.day);
    final expiry = DateTime.utc(
      expirationDate.year,
      expirationDate.month,
      expirationDate.day,
    );
    return expiry.difference(today).inDays;
  }

  bool get isExpired => isExpiredAt();

  bool get isExpiringToday => isExpiringTodayAt();

  int get daysUntilExpiration => daysUntilExpirationAt();
}

/// Stores an [IngestionSource] by name. A name this version does not know
/// reads as null instead of failing the whole document.
class _IngestionSourceConverter
    implements JsonConverter<IngestionSource?, String?> {
  const _IngestionSourceConverter();

  @override
  IngestionSource? fromJson(String? json) =>
      json == null ? null : IngestionSource.values.asNameMap()[json];

  @override
  String? toJson(IngestionSource? source) => source?.name;
}

/// Where a purchase was made: the store's name and, when the source names
/// one, the chain's id for it.
@freezed
abstract class PurchaseStore with _$PurchaseStore {
  const factory PurchaseStore({
    required String name,
    @JsonKey(includeIfNull: false) String? id,
  }) = _PurchaseStore;

  factory PurchaseStore.fromJson(Map<String, Object?> json) =>
      _$PurchaseStoreFromJson(json);
}

@freezed
abstract class Product with _$Product {
  const Product._();
  const factory Product({
    required String id,
    required String name,
    required String description,
    required String userId, // Owner of the product
    @Default([])
    List<ExpiryEntry> expiries, // Quantities and their expiration dates
    @Default(0) int nonExpiringQuantity,
    @Default({}) Map<String, int> shelfLifeHistory,
    @JsonKey(fromJson: ProductCategory.normalize) String? category,
    String? imageUrl,
    String? barcode,
    @JsonKey(includeIfNull: false) String? receiptChain,
    @JsonKey(includeIfNull: false) String? receiptLineName,
    @JsonKey(includeIfNull: false) bool? receiptMatched,
    @JsonKey(includeIfNull: false) int? receiptRemaining,
    @Default(false) bool isGlobal,

    /// registryType -> Scope in the shared `products` collection.
    /// - global: globally shared registry products
    /// - personal: user-owned registry products (templates)
    /// - current: concrete products used in inventories/shopping lists
    @Default('current') String registryType,
    String? mappedFromProductId,
    @Default([])
    List<String> tags, // Labels and tags from APIs like OpenFoodFacts
    // Lifecycle and purchase metadata (#325). Every field is optional, so a
    // document written before they existed still reads; specs/data-model.md
    // defines their meaning.

    /// Set by the repository when the document is created, in UTC.
    @JsonKey(includeIfNull: false) DateTime? createdAt,

    /// Set by the repository on every write, in UTC.
    @JsonKey(includeIfNull: false) DateTime? updatedAt,

    /// How the product was first added. A value this version does not know
    /// reads as null.
    @JsonKey(includeIfNull: false)
    @_IngestionSourceConverter()
    IngestionSource? source,
    @JsonKey(includeIfNull: false) DateTime? purchasedAt,

    /// Unit price of the latest purchase, in major units of [currency].
    @JsonKey(includeIfNull: false) double? price,

    /// ISO 4217 code of [price].
    @JsonKey(includeIfNull: false) String? currency,
    @JsonKey(includeIfNull: false) PurchaseStore? store,
  }) = _Product;

  factory Product.fromJson(Map<String, Object?> json) =>
      _$ProductFromJson(json);

  /// The pure-Dart copy navigation and history carry for this product.
  ProductSnapshot get snapshot => ProductSnapshot(
    productId: ProductId(id),
    name: name,
    barcode: barcode,
    category: category,
  );

  int? get observedShelfLifeDays => ObservedShelfLife.median(
    _recentObservations({
      ..._observations(expiries),
      ...shelfLifeHistory,
    }).values,
  );

  static Map<String, int> _observations(Iterable<ExpiryEntry> entries) {
    final observations = <String, int>{};
    for (final entry in entries) {
      final registered = entry.registeredAt;
      if (entry.estimated || registered == null) continue;
      final expiry = entry.expirationDate;
      final days = ObservedShelfLife.sample(
        registeredAt: registered,
        expiresAt: expiry,
      );
      if (days != null) {
        final registrationKey = registered.toUtc().toIso8601String();
        final expiryKey = expiry.toUtc().toIso8601String();
        observations['$registrationKey/$expiryKey'] = days;
      }
    }
    return observations;
  }

  Map<String, int> _archiveDepletedExpiries(List<int> left) =>
      _recentObservations({
        ..._observations([
          for (final (index, entry) in expiries.indexed)
            if (left[index] == 0) entry,
        ]),
        ...shelfLifeHistory,
      });

  static Map<String, int> _recentObservations(Map<String, int> history) {
    if (history.length <= ObservedShelfLife.maxSamples) return history;
    // Each key starts with the registration timestamp in UTC.
    final newestFirst = history.keys.toList()..sort((a, b) => b.compareTo(a));
    return {
      for (final key in newestFirst.take(ObservedShelfLife.maxSamples))
        key: history[key]!,
    };
  }

  int get openReceiptUnits {
    if (receiptLineName == null || receiptMatched == true) return 0;
    final available =
        nonExpiringQuantity +
        expiries
            .where((e) => e.estimated)
            .fold<int>(0, (total, e) => total + e.quantity);
    return math.min(receiptRemaining ?? available, available);
  }

  int get quantity =>
      nonExpiringQuantity +
      expiries.fold(0, (sum, entry) => sum + entry.quantity);

  /// A copy whose [quantity] changed by [delta], never below zero. A removal
  /// takes undated stock first and then the latest-expiring entries, so the
  /// soonest expiry dates are kept.
  Product adjustQuantity(int delta) {
    if (delta >= 0) {
      return copyWith(nonExpiringQuantity: nonExpiringQuantity + delta);
    }
    final undated = math.min(-delta, nonExpiringQuantity);
    var remaining = -delta - undated;
    final left = [for (final entry in expiries) entry.quantity];
    final latestFirst = List.generate(expiries.length, (index) => index)
      ..sort(
        (a, b) =>
            expiries[b].expirationDate.compareTo(expiries[a].expirationDate),
      );
    for (final index in latestFirst) {
      final taken = math.min(remaining, left[index]);
      left[index] -= taken;
      remaining -= taken;
    }
    return copyWith(
      nonExpiringQuantity: nonExpiringQuantity - undated,
      shelfLifeHistory: _archiveDepletedExpiries(left),
      expiries: [
        for (final (index, entry) in expiries.indexed)
          if (left[index] > 0) entry.copyWith(quantity: left[index]),
      ],
    );
  }

  /// Takes up to [quantity] units, soonest-expiring entries first and then the
  /// non-expiring pool. Returns the remaining product and what came from where.
  ({Product product, List<StockTake> takes}) takeStock(int quantity) {
    var remaining = quantity;
    final takes = <StockTake>[];
    final left = [for (final entry in expiries) entry.quantity];
    final soonestFirst = List.generate(expiries.length, (index) => index)
      ..sort(
        (a, b) =>
            expiries[a].expirationDate.compareTo(expiries[b].expirationDate),
      );
    for (final index in soonestFirst) {
      final taken = math.min(remaining, left[index]);
      if (taken <= 0) continue;
      left[index] -= taken;
      remaining -= taken;
      takes.add((
        expirationDate: expiries[index].expirationDate,
        quantity: taken,
        estimated: expiries[index].estimated,
        registeredAt: expiries[index].registeredAt,
      ));
    }
    final undated = math.min(remaining, nonExpiringQuantity);
    if (undated > 0) {
      takes.add((
        expirationDate: null,
        quantity: undated,
        estimated: false,
        registeredAt: null,
      ));
    }
    return (
      product: copyWith(
        nonExpiringQuantity: nonExpiringQuantity - undated,
        shelfLifeHistory: _archiveDepletedExpiries(left),
        expiries: [
          for (final (index, entry) in expiries.indexed)
            if (left[index] > 0) entry.copyWith(quantity: left[index]),
        ],
      ),
      takes: takes,
    );
  }

  /// A copy with [take] put back where it came from.
  Product returnStock(StockTake take) {
    final date = take.expirationDate;
    return date == null
        ? adjustQuantity(take.quantity)
        : withExpiry(
            date,
            quantity: take.quantity,
            estimated: take.estimated,
            registeredAt: take.registeredAt,
          );
  }

  /// A copy with [quantity] more expiring on [date]. It joins the entry of the
  /// same calendar day, if there is one, and is appended otherwise.
  ///
  /// Merging a confirmed entry and an estimated one keeps the day confirmed.
  /// [estimated] remains set only when both sides are estimates.
  Product withExpiry(
    DateTime date, {
    int quantity = 1,
    bool estimated = false,
    bool fromHistory = false,
    DateTime? registeredAt,
  }) {
    bool sameDay(DateTime a) =>
        a.year == date.year && a.month == date.month && a.day == date.day;
    final index = expiries.indexWhere((e) => sameDay(e.expirationDate));
    if (index < 0) {
      return copyWith(
        expiries: [
          ...expiries,
          ExpiryEntry(
            quantity: quantity,
            expirationDate: date,
            estimated: estimated,
            estimatedFromHistory: estimated && fromHistory ? true : null,
            registeredAt: registeredAt,
          ),
        ],
      );
    }
    final existing = expiries[index];
    // The confirmed side keeps its registration time. Two estimates, or two
    // confirmed dates, keep the one already stored.
    final mergedRegisteredAt = !existing.estimated && estimated
        ? existing.registeredAt
        : existing.estimated && !estimated
        ? registeredAt
        : existing.registeredAt ?? registeredAt;
    return copyWith(
      expiries: [
        for (final (i, entry) in expiries.indexed)
          if (i == index)
            entry.copyWith(
              quantity: entry.quantity + quantity,
              expirationDate: existing.estimated && !estimated
                  ? date
                  : entry.expirationDate,
              estimated: existing.estimated && estimated,
              estimatedFromHistory:
                  existing.estimated &&
                      estimated &&
                      fromHistory &&
                      existing.estimatedFromHistory == true
                  ? true
                  : null,
              registeredAt: mergedRegisteredAt,
            )
          else
            entry,
      ],
    );
  }

  // Helper method to get the soonest expiration date
  DateTime? get soonestExpirationDate {
    if (expiries.isEmpty) return null;
    return expiries
        .map((e) => e.expirationDate)
        .reduce((a, b) => a.isBefore(b) ? a : b);
  }

  /// Whether any quantity expired before the calendar day of [now], which
  /// defaults to the current [clock] time.
  bool isExpiredAt([DateTime? now]) => expiries.any((e) => e.isExpiredAt(now));

  /// Whether any quantity expires on the calendar day of [now].
  bool isExpiringTodayAt([DateTime? now]) =>
      expiries.any((e) => e.isExpiringTodayAt(now));

  bool get isExpired => isExpiredAt();

  bool get isExpiringToday => isExpiringTodayAt();

  // Helper method to check if any quantity is expiring soon (within 1–6 days)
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

  // Get product status based on expiration
  ProductStatus get status =>
      statusWithin(PreferencesConfig.defaultExpiringSoonDays);

  /// Status using an expiring-soon window of [expiringSoonDays] days.
  ProductStatus statusWithin(int expiringSoonDays, {DateTime? now}) {
    // Read the time once so every check sees the same calendar day.
    final current = now ?? clock.now();
    if (isExpiredAt(current)) return ProductStatus.expired;
    if (isExpiringTodayAt(current) ||
        isExpiringSoonWithin(expiringSoonDays, now: current)) {
      return ProductStatus.expiringSoon;
    }
    return ProductStatus.fresh;
  }

  Map<String, dynamic> toFirestoreRest() {
    return {
      'id': {'stringValue': id},
      'name': {'stringValue': name},
      'description': {'stringValue': description},
      'userId': {'stringValue': userId},
      'expiries': {
        'arrayValue': {
          'values': expiries.map((e) => e.toFirestoreRest()).toList(),
        },
      },
      'nonExpiringQuantity': {'integerValue': nonExpiringQuantity.toString()},
      if (shelfLifeHistory.isNotEmpty)
        'shelfLifeHistory': {
          'mapValue': {
            'fields': {
              for (final sample in shelfLifeHistory.entries)
                sample.key: {'integerValue': sample.value.toString()},
            },
          },
        },
      'category': {'stringValue': category ?? ''},
      'imageUrl': {'stringValue': imageUrl ?? ''},
      'barcode': {'stringValue': barcode ?? ''},
      if (receiptRemaining != null)
        'receiptRemaining': {'integerValue': receiptRemaining.toString()},
      if (receiptChain != null) 'receiptChain': {'stringValue': receiptChain},
      if (receiptLineName != null)
        'receiptLineName': {'stringValue': receiptLineName},
      if (receiptMatched != null)
        'receiptMatched': {'booleanValue': receiptMatched},
      'isGlobal': {'booleanValue': isGlobal},
      'tags': {
        'arrayValue': {
          'values': tags.map((t) => {'stringValue': t}).toList(),
        },
      },
    };
  }
}
