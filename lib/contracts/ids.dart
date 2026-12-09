/// Typed identifiers shared by commands, events, and outcomes.
///
/// Each ID wraps a non-empty string. The types are distinct, so an ID cannot
/// be passed where another kind is expected. Each `fromJson` constructor
/// rejects an empty string; create an ID directly only with a non-empty value.
library;

String _validated(String value) {
  if (value.isEmpty) {
    throw const FormatException('An ID must not be empty');
  }
  return value;
}

/// The person or group that owns data.
final class OwnerId {
  const OwnerId(this.value);

  /// Creates an ID from its JSON form, a plain string.
  factory OwnerId.fromJson(String json) => OwnerId(_validated(json));

  final String value;

  @override
  bool operator ==(Object other) => other is OwnerId && other.value == value;

  @override
  int get hashCode => Object.hash(runtimeType, value);

  @override
  String toString() => 'OwnerId($value)';

  String toJson() => value;
}

/// A product in the catalogue.
final class ProductId {
  const ProductId(this.value);

  factory ProductId.fromJson(String json) => ProductId(_validated(json));

  final String value;

  @override
  bool operator ==(Object other) => other is ProductId && other.value == value;

  @override
  int get hashCode => Object.hash(runtimeType, value);

  @override
  String toString() => 'ProductId($value)';

  String toJson() => value;
}

/// One entry in an owner's inventory: a product with a quantity and expiry.
final class InventoryEntryId {
  const InventoryEntryId(this.value);

  factory InventoryEntryId.fromJson(String json) =>
      InventoryEntryId(_validated(json));

  final String value;

  @override
  bool operator ==(Object other) =>
      other is InventoryEntryId && other.value == value;

  @override
  int get hashCode => Object.hash(runtimeType, value);

  @override
  String toString() => 'InventoryEntryId($value)';

  String toJson() => value;
}

/// One entry on a shopping list.
final class ListEntryId {
  const ListEntryId(this.value);

  factory ListEntryId.fromJson(String json) => ListEntryId(_validated(json));

  final String value;

  @override
  bool operator ==(Object other) =>
      other is ListEntryId && other.value == value;

  @override
  int get hashCode => Object.hash(runtimeType, value);

  @override
  String toString() => 'ListEntryId($value)';

  String toJson() => value;
}

/// Identifies one stock operation. Applying the same [OperationId] twice has
/// the same result as applying it once, and it names the effect to revert.
final class OperationId {
  const OperationId(this.value);

  factory OperationId.fromJson(String json) => OperationId(_validated(json));

  final String value;

  @override
  bool operator ==(Object other) =>
      other is OperationId && other.value == value;

  @override
  int get hashCode => Object.hash(runtimeType, value);

  @override
  String toString() => 'OperationId($value)';

  String toJson() => value;
}
