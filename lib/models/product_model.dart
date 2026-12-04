import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:foodsavr_core/foodsavr_core.dart' show ObservedShelfLife;
import 'package:easy_localization/easy_localization.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:foodsavr_core/foodsavr_core.dart';

import '../constants/preferences_config.dart';
import '../constants/product_categories.dart';
import 'inventory_command.dart';

part 'product_model.freezed.dart';
part 'product_model.g.dart';

/// Product status based on expiration date
enum ProductStatus {
  fresh,
  expiringSoon,
  expired;

  /// Get status color for the given color scheme
  Color getColor(ColorScheme colorScheme) {
    switch (this) {
      case ProductStatus.fresh:
        return colorScheme.primary;
      case ProductStatus.expiringSoon:
        return colorScheme.tertiary;
      case ProductStatus.expired:
        return colorScheme.error;
    }
  }

  /// Get status message
  String getMessage() {
    switch (this) {
      case ProductStatus.fresh:
        return 'product.status_fresh'.tr();
      case ProductStatus.expiringSoon:
        return 'product.status_expires_soon'.tr();
      case ProductStatus.expired:
        return 'product.status_expired'.tr();
    }
  }

  /// Get status icon
  IconData getIcon() {
    switch (this) {
      case ProductStatus.fresh:
        return Icons.check_circle_outline;
      case ProductStatus.expiringSoon:
        return Icons.warning_amber_rounded;
      case ProductStatus.expired:
        return Icons.error_outline;
    }
  }
}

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

  String label(String dateText) => estimated
      ? 'batchExpiry.estimatedDate'.tr(namedArgs: {'date': dateText})
      : dateText;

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

  bool get isExpired {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expiry = DateTime(
      expirationDate.year,
      expirationDate.month,
      expirationDate.day,
    );
    return expiry.isBefore(today);
  }

  bool get isExpiringToday {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expiry = DateTime(
      expirationDate.year,
      expirationDate.month,
      expirationDate.day,
    );
    return expiry.isAtSameMomentAs(today);
  }

  int get daysUntilExpiration {
    // Compare calendar days in UTC so a daylight-saving change between today
    // and the expiry date cannot shorten the difference by an hour.
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final expiry = DateTime.utc(
      expirationDate.year,
      expirationDate.month,
      expirationDate.day,
    );
    return expiry.difference(today).inDays;
  }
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
  }) = _Product;

  factory Product.fromJson(Map<String, Object?> json) =>
      _$ProductFromJson(json);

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

  // Helper method to get total quantity
  int? get observedShelfLifeDays => ObservedShelfLife.median([
    for (final entry in expiries)
      if (!entry.estimated && entry.registeredAt != null)
        ?ObservedShelfLife.sample(
          registeredAt: entry.registeredAt!,
          expiresAt: entry.expirationDate,
        ),
  ]);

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

  // Helper method to check if any quantity is expired
  bool get isExpired {
    return expiries.any((e) => e.isExpired);
  }

  // Helper method to check if any quantity is expiring today
  bool get isExpiringToday {
    return expiries.any((e) => e.isExpiringToday);
  }

  // Helper method to check if any quantity is expiring soon (within 1–6 days)
  bool get isExpiringSoon =>
      isExpiringSoonWithin(PreferencesConfig.defaultExpiringSoonDays);

  /// Whether any quantity expires within 1 to [days] days (today excluded).
  bool isExpiringSoonWithin(int days) {
    return expiries.any((e) {
      final remaining = e.daysUntilExpiration;
      return remaining > 0 && remaining <= days;
    });
  }

  /// Days to the oldest expired entry or the nearest non-expired entry.
  int? daysUntilFirstExpiry({required bool expired}) {
    int? first;
    for (final entry in expiries) {
      final days = entry.daysUntilExpiration;
      if ((days < 0) == expired && (first == null || days < first)) {
        first = days;
      }
    }
    return first;
  }

  // Soonest days until expiration (negative if expired)
  int? get daysUntilExpiration {
    if (expiries.isEmpty) return null;
    return expiries
        .map((e) => e.daysUntilExpiration)
        .reduce((a, b) => a < b ? a : b);
  }

  // Get product status based on expiration
  ProductStatus get status =>
      statusWithin(PreferencesConfig.defaultExpiringSoonDays);

  /// Status using an expiring-soon window of [expiringSoonDays] days.
  ProductStatus statusWithin(int expiringSoonDays) {
    if (isExpired) return ProductStatus.expired;
    if (isExpiringToday || isExpiringSoonWithin(expiringSoonDays)) {
      return ProductStatus.expiringSoon;
    }
    return ProductStatus.fresh;
  }

  /// Get a friendly status message for display
  String getFriendlyStatus({bool compact = false}) {
    final days = daysUntilExpiration;
    if (isExpired) {
      return compact
          ? 'product.status_compact_exp'.tr()
          : 'product.status_expired'.tr();
    }
    if (isExpiringToday) return 'product.status_today'.tr();
    if (days != null && days > 0) {
      return 'product.status_days_remaining'.tr(
        namedArgs: {'days': days.toString()},
      );
    }
    return status.getMessage();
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
