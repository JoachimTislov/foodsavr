import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';

/// Bridges any registered [SourceAdapter] into the intake domain's
/// [ExternalPurchaseSource] (ADR 0013, S5).
///
/// The legacy adapters keep their own interface and DI registrations; the
/// intake domain sees only the neutral source shape, and a new store plugs
/// in by registering a [SourceAdapter] alone.
class SourceAdapterBridge implements ExternalPurchaseSource {
  SourceAdapterBridge(this._adapter);

  final SourceAdapter _adapter;

  @override
  String get id => _adapter.id;

  @override
  String get displayName => _adapter.displayName;

  @override
  bool get supportsPurchaseHistory =>
      _adapter.capabilities.contains(SourceCapability.purchaseHistory);

  @override
  Future<ExternalPurchasePage> listTransactions({String? since}) async {
    try {
      final page = await _adapter.listTransactions(since: since);
      return ExternalPurchasePage([
        for (final transaction in page.transactions)
          ExternalPurchaseTransaction(
            externalId: transaction.externalId,
            chain: transaction.chain,
            lines: [
              for (final line in transaction.lines)
                ExternalPurchaseLine(
                  externalId: line.externalId,
                  name: line.name,
                  quantity: line.quantity.toDouble(),
                  barcode: line.barcode,
                ),
            ],
          ),
      ], nextCursor: page.cursor);
    } on SourceException catch (error) {
      if (error.kind == SourceErrorKind.notConnected) {
        throw ExternalSourceNotConnectedException(_adapter.id);
      }
      rethrow;
    }
  }
}
