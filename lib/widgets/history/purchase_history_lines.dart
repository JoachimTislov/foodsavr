import '../../contracts/domain_event.dart';
import '../../contracts/purchase_observed.dart';
import '../../services/purchase_history_service.dart';

/// Where a purchase line was observed.
enum PurchaseHistoryOrigin {
  /// A scanned or imported receipt.
  receipt,

  /// A store the owner connected.
  store,
}

/// One kept product on the purchase history surface.
///
/// The surface lists facts only. It has no next-purchase suggestion, and a
/// shopping-list check-off is not a line.
final class PurchaseHistoryLine {
  const PurchaseHistoryLine({
    required this.name,
    required this.purchasedAt,
    required this.origin,
    this.store,
    this.spend,
    this.currency,
  });

  /// Product name as recorded on the purchase.
  final String name;

  /// When the purchase happened.
  final DateTime purchasedAt;

  /// Receipt or connected store.
  final PurchaseHistoryOrigin origin;

  /// Store chain, when [origin] is a connected store and the chain is known.
  final String? store;

  /// Amount paid for this line, when the purchase carried a price.
  final double? spend;

  /// ISO 4217 code of [spend], when the purchase named one.
  final String? currency;

  /// `51.00 NOK` when both amount and currency are known, the amount alone
  /// when the currency is missing, and null when there is no price.
  String? get spendLabel {
    final amount = spend;
    if (amount == null) return null;
    final value = amount.toStringAsFixed(2);
    final code = currency;
    if (code == null || code.isEmpty) return value;
    return '$value $code';
  }

  @override
  bool operator ==(Object other) =>
      other is PurchaseHistoryLine &&
      other.name == name &&
      other.purchasedAt == purchasedAt &&
      other.origin == origin &&
      other.store == store &&
      other.spend == spend &&
      other.currency == currency;

  @override
  int get hashCode =>
      Object.hash(name, purchasedAt, origin, store, spend, currency);

  @override
  String toString() =>
      'PurchaseHistoryLine($name, $purchasedAt, $origin, store: $store, '
      'spend: $spend $currency)';
}

/// The lines a purchase history surface shows, newest first.
///
/// [events] contribute only `purchase.recorded` lines. [local] contributes
/// receipt entries from [PurchaseHistoryService]; a manual check-off is left
/// out. A missing or negative price leaves the line in place without a spend.
List<PurchaseHistoryLine> purchaseHistoryLines({
  required List<DomainEvent> events,
  required List<Map<String, dynamic>> local,
}) {
  final lines = [
    for (final event in events) ..._eventLines(event),
    for (final entry in local) ?_localLine(entry),
  ];
  final ordered = lines.indexed.toList()
    ..sort((a, b) {
      final byTime = b.$2.purchasedAt.compareTo(a.$2.purchasedAt);
      if (byTime != 0) return byTime;
      return a.$1.compareTo(b.$1);
    });
  return [for (final (_, line) in ordered) line];
}

const _observationPrefix = 'purchase:';

PurchaseHistoryOrigin _origin(PurchaseObserved observation) {
  final id = observation.observationId;
  if (!id.startsWith(_observationPrefix)) return PurchaseHistoryOrigin.store;
  final rest = id.substring(_observationPrefix.length);
  final separator = rest.indexOf(':');
  if (separator <= 0) return PurchaseHistoryOrigin.store;
  final source = Uri.decodeComponent(rest.substring(0, separator));
  return source == PurchaseSource.receipt.name
      ? PurchaseHistoryOrigin.receipt
      : PurchaseHistoryOrigin.store;
}

Iterable<PurchaseHistoryLine> _eventLines(DomainEvent event) sync* {
  if (event is! PurchaseRecorded) return;
  final origin = _origin(event.observation);
  final chain = event.observation.store?.trim();
  final store = chain == null || chain.isEmpty ? null : chain;
  for (final item in event.observation.items) {
    final name = _keptName(item.product.name);
    if (name == null) continue;
    final price = item.unitPrice;
    final double? spend;
    final String? currency;
    if (price == null || price < 0) {
      spend = null;
      currency = null;
    } else {
      spend = price * item.quantity;
      final code = item.currency;
      currency = code == null || code.isEmpty ? null : code;
    }
    yield PurchaseHistoryLine(
      name: name,
      purchasedAt: event.occurredAt,
      origin: origin,
      store: origin == PurchaseHistoryOrigin.store ? store : null,
      spend: spend,
      currency: currency,
    );
  }
}

PurchaseHistoryLine? _localLine(Map<String, dynamic> entry) {
  if (entry['source'] != PurchaseSource.receipt.name) return null;
  final rawName = entry['name'];
  if (rawName is! String) return null;
  final name = _keptName(rawName);
  if (name == null) return null;
  final rawAt = entry['purchasedAt'];
  if (rawAt is! String) return null;
  final purchasedAt = DateTime.tryParse(rawAt);
  if (purchasedAt == null) return null;
  return PurchaseHistoryLine(
    name: name,
    purchasedAt: purchasedAt,
    origin: PurchaseHistoryOrigin.receipt,
  );
}

String? _keptName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return null;
  return trimmed;
}
