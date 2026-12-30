/// The intake domain's public boundary (ADR 0013, #771).
///
/// Intake is the external boundary: receipt OCR, barcode scanning, and
/// loyalty adapters. Session-only receipt-line tracking lives here so a
/// later barcode scan can match an ingested line. Nothing external is
/// persisted (D5).
library;

export 'src/duplicate_detector.dart';
export 'src/session_receipt_line_tracker.dart';

/// One receipt line still open for matching in this session: which product
/// it became, the chain and label it was bought under, and how many units
/// still wait for their barcode scan.
///
/// The state is session-only (D5): nothing here is persisted, and a line a
/// session never matched is gone when the session ends (#768).
final class IntakeReceiptLine {
  const IntakeReceiptLine({
    required this.productId,
    required this.lineName,
    required this.remainingUnits,
    this.chain,
  });

  /// The product the ingested line became.
  final String productId;

  /// The store chain shown on the receipt, when the source names one.
  final String? chain;

  /// The label as printed on the receipt.
  final String lineName;

  /// Units of the line not matched to a scan yet.
  final int remainingUnits;

  @override
  bool operator ==(Object other) =>
      other is IntakeReceiptLine &&
      other.productId == productId &&
      other.chain == chain &&
      other.lineName == lineName &&
      other.remainingUnits == remainingUnits;

  @override
  int get hashCode =>
      Object.hash(runtimeType, productId, chain, lineName, remainingUnits);

  @override
  String toString() =>
      'IntakeReceiptLine($productId, chain: $chain, $lineName, '
      'remaining: $remainingUnits)';
}

/// Tracks the receipt lines of the current session (S4): which ingested
/// products are still open, so a later barcode scan can match them, without
/// any of it reaching a stored product.
abstract interface class IntakeReceiptLineTracker {
  /// Records [units] units of the receipt line [lineName] bought at [chain]
  /// as [productId]. A repeated track of the same product replaces its
  /// entry.
  void track({
    required String productId,
    required String lineName,
    required int units,
    String? chain,
  });

  /// The open line recorded for [productId], or null when none is tracked.
  IntakeReceiptLine? entryFor(String productId);

  /// Units of [productId] still waiting for a scan; 0 when untracked or
  /// already fully matched.
  int openUnitsFor(String productId);

  /// Consumes [units] units of [productId]'s open line, down to 0: an
  /// exhausted line stops being tracked. Returns the entry as it was before
  /// the consume, so the caller can still read its [IntakeReceiptLine.chain]
  /// and [IntakeReceiptLine.lineName]; null when nothing is tracked.
  IntakeReceiptLine? consume(String productId, int units);

  /// Puts [units] unmatched units back on [productId]'s open line. A line
  /// this session exhausted is reopened with the chain and label last
  /// tracked for it; unknown products are ignored.
  void restore(String productId, int units);

  /// Drops every tracked line of the session.
  void clear();
}

/// One purchased line as an external source reported it.
final class ExternalPurchaseLine {
  const ExternalPurchaseLine({
    required this.externalId,
    required this.name,
    this.quantity = 1,
    this.barcode,
    this.price,
    this.currency,
  });

  /// The source's own id of the product.
  final String externalId;

  /// The label the source prints for the product.
  final String name;

  /// How many units the line holds.
  final double quantity;

  /// The product's barcode, when the source reports one.
  final String? barcode;

  /// The price paid for one unit, in major units of [currency].
  final double? price;

  /// ISO 4217 code of [price].
  final String? currency;

  @override
  String toString() =>
      'ExternalPurchaseLine($externalId, $name, quantity: $quantity)';
}

/// One purchase as an external source reported it.
final class ExternalPurchaseTransaction {
  const ExternalPurchaseTransaction({
    required this.externalId,
    required this.chain,
    required this.lines,
    this.purchasedAt,
  });

  /// Stable across listings, so the same purchase ingests once whatever the
  /// session ([IntakeChannel.external]).
  final String externalId;

  /// The store chain the purchase was made at.
  final String chain;

  /// When the purchase happened, when the source reports it.
  final DateTime? purchasedAt;

  final List<ExternalPurchaseLine> lines;

  @override
  String toString() =>
      'ExternalPurchaseTransaction($externalId, $chain, ${lines.length} lines)';
}

/// The transactions one listing returned and where the next one continues.
final class ExternalPurchasePage {
  const ExternalPurchasePage(this.transactions, {this.nextCursor});

  final List<ExternalPurchaseTransaction> transactions;

  /// Passed as `since` to list the next page; null when there are no more.
  final String? nextCursor;
}

/// An external purchase source (loyalty API, receipt mailbox, ...) behind
/// one intake-owned interface. Sources plug in through
/// [ExternalSourceRegistry]; the domain never knows a provider list.
abstract interface class ExternalPurchaseSource {
  /// Unique among the registered sources; keys the deterministic external
  /// operation ids.
  String get id;

  /// The name shown to a user.
  String get displayName;

  /// Whether the source can list [ExternalPurchaseTransaction]s at all.
  bool get supportsPurchaseHistory;

  /// Lists the transactions after the cursor [since], or every transaction
  /// when it is null.
  ///
  /// Throws [ExternalSourceNotConnectedException] when the owner has not
  /// connected the source.
  Future<ExternalPurchasePage> listTransactions({String? since});
}

/// The owner has not connected [sourceId], or its grant is gone.
final class ExternalSourceNotConnectedException implements Exception {
  const ExternalSourceNotConnectedException(this.sourceId, [this.message]);

  /// The source that is not connected; identifies it without user data.
  final String sourceId;
  final String? message;

  @override
  String toString() => message == null
      ? 'ExternalSourceNotConnectedException($sourceId)'
      : 'ExternalSourceNotConnectedException($sourceId): $message';
}

/// Every registered [ExternalPurchaseSource], immutable and alphabetically
/// ordered by display name (then id), with no room for a duplicate id.
final class ExternalSourceRegistry {
  ExternalSourceRegistry(Iterable<ExternalPurchaseSource> sources) {
    final ordered = sources.toList()
      ..sort((a, b) {
        final byName = a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        );
        return byName == 0 ? a.id.compareTo(b.id) : byName;
      });
    final ids = <String>{};
    for (final source in ordered) {
      if (!ids.add(source.id)) {
        throw ArgumentError('Two sources for ${source.id}');
      }
    }
    this.sources = List.unmodifiable(ordered);
  }

  /// The registered sources, alphabetically by display name then id.
  late final List<ExternalPurchaseSource> sources;

  /// The source with [id], or null when none is registered.
  ExternalPurchaseSource? byId(String id) {
    for (final source in sources) {
      if (source.id == id) return source;
    }
    return null;
  }

  /// The sources that can list purchases, in registry order.
  Iterable<ExternalPurchaseSource> get withPurchaseHistory =>
      sources.where((source) => source.supportsPurchaseHistory);
}
