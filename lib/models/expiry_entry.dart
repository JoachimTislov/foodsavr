import 'package:clock/clock.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'expiry_entry.freezed.dart';
part 'expiry_entry.g.dart';

/// Entry for a specific quantity expiring on a specific date.
///
/// This is an inventory-side projection of one stock batch, not a product
/// field: `Product` documents carry catalog identity only and never an
/// expiry date (#118, #1241). [estimated], [unmatched] and [registeredAt]
/// stay optional so a document written before they existed still reads:
/// confirmed, already matched, and with no registration time.
@freezed
abstract class ExpiryEntry with _$ExpiryEntry {
  const ExpiryEntry._();
  const factory ExpiryEntry({
    required int quantity,
    required DateTime expirationDate,

    /// True when [expirationDate] was estimated. Older documents omit it.
    @Default(false) bool estimated,
    @JsonKey(includeIfNull: false) bool? estimatedFromHistory,

    /// True while these units still wait for a barcode match. Distinct from
    /// [estimated]: confirming a date does not close the receipt line.
    @Default(false) bool unmatched,

    /// When this unit was registered. Older documents omit it.
    DateTime? registeredAt,

    /// The inventory entry this row was copied from. Not stored on `products`.
    @JsonKey(includeFromJson: false, includeToJson: false)
    String? inventoryEntryId,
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
          if (unmatched) 'unmatched': {'booleanValue': true},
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
