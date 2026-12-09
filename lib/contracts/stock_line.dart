/// One product and the quantity a stock command applies to it.
library;

import 'product_snapshot.dart';

final class StockLine {
  const StockLine({required this.product, required this.quantity});

  factory StockLine.fromJson(Map<String, dynamic> json) => StockLine(
    product: ProductSnapshot.fromJson(json['product'] as Map<String, dynamic>),
    quantity: (json['quantity'] as num).toDouble(),
  );

  static List<StockLine> listFromJson(Object? json) => [
    for (final line in json as List)
      StockLine.fromJson(line as Map<String, dynamic>),
  ];

  final ProductSnapshot product;

  /// A positive number of [ProductSnapshot.unit].
  final double quantity;

  Map<String, dynamic> toJson() => {
    'product': product.toJson(),
    'quantity': quantity,
  };

  @override
  bool operator ==(Object other) =>
      other is StockLine &&
      other.product == product &&
      other.quantity == quantity;

  @override
  int get hashCode => Object.hash(runtimeType, product, quantity);

  @override
  String toString() => 'StockLine($product, $quantity)';
}
