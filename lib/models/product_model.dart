import 'package:clock/clock.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:core/core.dart';

import '../contracts/ids.dart';
import '../contracts/product_snapshot.dart';
import '../constants/product_categories.dart';

part 'product_model.freezed.dart';
part 'product_model.g.dart';

/// Entry for a specific quantity expiring on a specific date.
///
/// [estimated], [unmatched] and [registeredAt] stay optional so a document
/// written before they existed still reads: confirmed, already matched, and
/// with no registration time.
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
    @JsonKey(fromJson: ProductCategory.normalize) String? category,
    String? imageUrl,
    String? barcode,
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

  Map<String, dynamic> toFirestoreRest() {
    return {
      'id': {'stringValue': id},
      'name': {'stringValue': name},
      'description': {'stringValue': description},
      'userId': {'stringValue': userId},
      'category': {'stringValue': category ?? ''},
      'imageUrl': {'stringValue': imageUrl ?? ''},
      'barcode': {'stringValue': barcode ?? ''},
      'isGlobal': {'booleanValue': isGlobal},
      'tags': {
        'arrayValue': {
          'values': tags.map((t) => {'stringValue': t}).toList(),
        },
      },
    };
  }
}
