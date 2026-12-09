/// An immutable copy of the product facts a record must keep.
///
/// History, inventory, and lists store a snapshot so a record stays readable
/// after the product is renamed or deleted from the catalogue.
library;

import 'ids.dart';

final class ProductSnapshot {
  const ProductSnapshot({
    required this.productId,
    required this.name,
    this.barcode,
    this.category,
    this.unit,
  });

  factory ProductSnapshot.fromJson(Map<String, dynamic> json) {
    return ProductSnapshot(
      productId: ProductId.fromJson(json['productId'] as String),
      name: json['name'] as String,
      barcode: json['barcode'] as String?,
      category: json['category'] as String?,
      unit: json['unit'] as String?,
    );
  }

  final ProductId productId;
  final String name;

  /// The scanned code, when the product was identified by one.
  final String? barcode;
  final String? category;

  /// The unit quantities are counted in, for example `kg` or `pcs`.
  final String? unit;

  Map<String, dynamic> toJson() => {
    'productId': productId.toJson(),
    'name': name,
    'barcode': barcode,
    'category': category,
    'unit': unit,
  };

  @override
  bool operator ==(Object other) =>
      other is ProductSnapshot &&
      other.productId == productId &&
      other.name == name &&
      other.barcode == barcode &&
      other.category == category &&
      other.unit == unit;

  @override
  int get hashCode =>
      Object.hash(runtimeType, productId, name, barcode, category, unit);

  @override
  String toString() =>
      'ProductSnapshot($productId, $name, barcode: $barcode, '
      'category: $category, unit: $unit)';
}
