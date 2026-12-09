/// An owner's normalized view of a purchase they opted in to record.
///
/// The intake domain normalizes an external source (a receipt, a loyalty
/// transaction) into this shape. The raw external payload never leaves intake;
/// only this normalized form reaches history, and only with the owner's
/// consent.
library;

import 'ids.dart';
import 'product_snapshot.dart';
import 'src/list_equality.dart';

final class PurchaseObserved {
  const PurchaseObserved({
    required this.observationId,
    required this.ownerId,
    required this.occurredAt,
    required this.items,
    this.store,
  });

  factory PurchaseObserved.fromJson(Map<String, dynamic> json) =>
      PurchaseObserved(
        observationId: json['observationId'] as String,
        ownerId: OwnerId.fromJson(json['ownerId'] as String),
        occurredAt: DateTime.parse(json['occurredAt'] as String),
        items: [
          for (final item in json['items'] as List)
            PurchasedItem.fromJson(item as Map<String, dynamic>),
        ],
        store: json['store'] as String?,
      );

  /// Stable ID of the observation, so recording it twice is a no-op.
  final String observationId;
  final OwnerId ownerId;
  final DateTime occurredAt;

  /// The purchased products, one per receipt line.
  final List<PurchasedItem> items;

  /// The store or provider the purchase was observed at, when known.
  final String? store;

  Map<String, dynamic> toJson() => {
    'observationId': observationId,
    'ownerId': ownerId.toJson(),
    'occurredAt': occurredAt.toUtc().toIso8601String(),
    'items': [for (final item in items) item.toJson()],
    'store': store,
  };

  @override
  bool operator ==(Object other) =>
      other is PurchaseObserved &&
      other.observationId == observationId &&
      other.ownerId == ownerId &&
      other.occurredAt.toUtc() == occurredAt.toUtc() &&
      other.store == store &&
      sameList(other.items, items);

  @override
  int get hashCode => Object.hash(
    runtimeType,
    observationId,
    ownerId,
    occurredAt.toUtc(),
    store,
  );

  @override
  String toString() =>
      'PurchaseObserved($observationId, $ownerId, $occurredAt, $items, '
      'store: $store)';
}

/// One purchased product and what was paid for it.
final class PurchasedItem {
  const PurchasedItem({
    required this.product,
    required this.quantity,
    this.unitPrice,
    this.currency,
  });

  factory PurchasedItem.fromJson(Map<String, dynamic> json) => PurchasedItem(
    product: ProductSnapshot.fromJson(json['product'] as Map<String, dynamic>),
    quantity: (json['quantity'] as num).toDouble(),
    unitPrice: (json['unitPrice'] as num?)?.toDouble(),
    currency: json['currency'] as String?,
  );

  final ProductSnapshot product;
  final double quantity;

  /// The price paid for one [ProductSnapshot.unit], before discounts.
  final double? unitPrice;

  /// ISO 4217 currency code of [unitPrice], for example `NOK`.
  final String? currency;

  Map<String, dynamic> toJson() => {
    'product': product.toJson(),
    'quantity': quantity,
    'unitPrice': unitPrice,
    'currency': currency,
  };

  @override
  bool operator ==(Object other) =>
      other is PurchasedItem &&
      other.product == product &&
      other.quantity == quantity &&
      other.unitPrice == unitPrice &&
      other.currency == currency;

  @override
  int get hashCode =>
      Object.hash(runtimeType, product, quantity, unitPrice, currency);

  @override
  String toString() =>
      'PurchasedItem($product, $quantity, unitPrice: $unitPrice, '
      'currency: $currency)';
}
