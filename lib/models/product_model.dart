import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:core/core.dart';

import '../contracts/ids.dart';
import '../contracts/product_snapshot.dart';
import '../constants/product_categories.dart';

part 'product_model.freezed.dart';
part 'product_model.g.dart';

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
