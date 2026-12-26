import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';

/// What a purchase source can deliver.
enum SourceCapability {
  purchaseHistory,
  productCatalog,
  offers,
  loyaltyCode,
  productEnrichment,
}

/// Why a source could not answer.
enum SourceErrorKind {
  /// The user has not connected the source, or its grant is gone.
  notConnected,

  /// The source rejected the grant; the user has to reconnect.
  unauthorized,

  /// The source asked the client to slow down.
  rateLimited,

  /// The source answered in a shape the adapter does not understand.
  schemaChanged,

  /// The source could not be reached, failed, or is not built yet.
  unavailable,
}

/// A typed failure from a [SourceAdapter] or the client behind it.
class SourceException implements Exception {
  const SourceException(this.kind, [this.message, this.retryAfter]);

  final SourceErrorKind kind;
  final String? message;
  final Duration? retryAfter;

  @override
  String toString() => message == null
      ? 'SourceException(${kind.name})'
      : 'SourceException(${kind.name}): $message';
}

/// One purchased line as the source reported it.
class RawTransactionLine {
  const RawTransactionLine({
    required this.externalId,
    required this.name,
    this.quantity = 1,
    this.barcode,
  });

  /// The source's product code.
  final String externalId;
  final String name;
  final int quantity;
  final String? barcode;
}

/// One purchase as the source reported it.
class RawTransaction {
  const RawTransaction({
    required this.externalId,
    required this.chain,
    required this.lines,
  });

  /// Stable across listings, so repeated imports can be deduplicated.
  final String externalId;

  /// The store chain shown on the receipt, for example `Rema 1000`.
  final String chain;
  final List<RawTransactionLine> lines;
}

/// The transactions one listing returned and where the next one continues.
class TransactionPage {
  const TransactionPage(this.transactions, {this.cursor});

  final List<RawTransaction> transactions;

  /// Passed as `since` to list the next, newer transactions. Null when
  /// there are no more, or when the source cannot list incrementally; it
  /// then returns every transaction, and only [RawTransaction.externalId]
  /// tells an earlier import apart. The import follows the cursors until
  /// one is null or repeated, or a page is empty.
  final String? cursor;
}

/// A purchase source (store loyalty API, receipt e-mail, ...) behind one
/// interface. The connection list and the import iterate the registered
/// adapters (`SourceAdapterRegistry`), so a new source plugs in by
/// registering an adapter in DI:
///
/// ```dart
/// @named // registers it under its class name
/// @LazySingleton(as: SourceAdapter)
/// class MyAdapter implements SourceAdapter { ... }
/// ```
abstract interface class SourceAdapter {
  /// Unique among the registered adapters. The connection list, the
  /// sign-in route and the import key the source by it.
  String get id;
  String get displayName;

  /// Asset path of the logo shown in the connection list.
  String get logoPath;
  Set<SourceCapability> get capabilities;

  /// The state the connection list shows, or null when the source is not
  /// offered in this build or environment.
  Future<Connection?> connection();

  /// Whether [connect] runs in the shared sign-in WebView, which the
  /// connection list opens for it. Otherwise the list calls [connect]
  /// directly and the source shows whatever sign-in UI it needs.
  bool get usesWebView;

  /// Runs the source's sign-in flow and stores its grant.
  Future<void> connect();

  /// Stops a running [connect], which then ends without connecting.
  void cancelConnect();

  /// Revokes and clears the grant. [account] is the FoodSavr account that
  /// confirmed; when it is no longer signed in nothing happens.
  Future<void> disconnect({String? account});

  /// Lists transactions after the cursor [since], or every transaction when
  /// it is null.
  ///
  /// Throws [SourceException].
  Future<TransactionPage> listTransactions({String? since});
}
