import 'package:freezed_annotation/freezed_annotation.dart';

part 'shopping_text_item.freezed.dart';
part 'shopping_text_item.g.dart';

/// A free-text shopping-list entry that is not backed by a product.
@freezed
abstract class ShoppingTextItem with _$ShoppingTextItem {
  /// Starts every item ID, which sets it apart from a product ID.
  static const idPrefix = 'text_';

  const factory ShoppingTextItem({
    required String name,
    @Default(1) int quantity,
  }) = _ShoppingTextItem;

  const ShoppingTextItem._();

  factory ShoppingTextItem.fromJson(Map<String, dynamic> json) =>
      _$ShoppingTextItemFromJson(json);
}
