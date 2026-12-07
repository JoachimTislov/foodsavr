import 'package:foodsavr/features/third_party_integration/clients/rema_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:http/http.dart' as http;
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import 'oauth_source_adapter.dart';

/// Rema 1000 purchase history.
@named
@LazySingleton(as: SourceAdapter)
class RemaAdapter extends OAuthSourceAdapter {
  RemaAdapter(
    IOAuthService oauth,
    this._logger,
    this._credentials,
    this._http, {
    @ignoreParam RemaClient? client,
  }) : _injectedClient = client,
       super(Provider.rema, oauth);

  static const chain = 'Rema 1000';

  final Logger _logger;
  final StoreCredentials _credentials;
  final http.Client _http;
  final RemaClient? _injectedClient;

  // The client reads its keys from the environment on construction, so it is
  // created on first use to keep startup independent of the env file.
  late final RemaClient _client =
      _injectedClient ?? RemaClient(_logger, _credentials, _http);

  @override
  Set<SourceCapability> get capabilities => const {
    SourceCapability.purchaseHistory,
  };

  /// Rema lists every receipt: [since] is ignored and the cursor is null.
  ///
  /// Only rows with a product code and a product name are purchases; the
  /// rest are deposits, bags and discounts. Throws [StoreAccountChanged] when
  /// the signed-in FoodSavr account or session changes during the listing.
  @override
  Future<TransactionPage> listTransactions({String? since}) async {
    final account = _credentials.account;
    final session = _credentials.accountGeneration;
    bool sessionChanged() =>
        _credentials.account != account ||
        _credentials.accountGeneration != session;

    Future<T> forSession<T>(Future<T> Function() run) async {
      if (sessionChanged()) throw const StoreAccountChanged();
      try {
        final result = await run();
        if (sessionChanged()) throw const StoreAccountChanged();
        return result;
      } on SourceException {
        if (sessionChanged()) throw const StoreAccountChanged();
        rethrow;
      }
    }

    final transactions = <RawTransaction>[];
    for (final head in await forSession(_client.getTransactions)) {
      for (final transaction in head.transactions ?? const []) {
        final id = transaction.id;
        if (id == null) continue;
        final details = await forSession(
          () => _client.getTransactionDetails(id),
        );
        transactions.add(
          RawTransaction(
            externalId: '$id',
            chain: chain,
            lines: [
              for (final row in details.rows ?? const [])
                if (row.productCode case final code?
                    when row.prodtxt1 != null || row.prodtxt2 != null)
                  RawTransactionLine(
                    externalId: code,
                    name: row.name,
                    quantity: row.pieces ?? 1,
                    barcode: row.prodtxt3,
                  ),
            ],
          ),
        );
      }
    }
    if (sessionChanged()) throw const StoreAccountChanged();
    return TransactionPage(transactions);
  }
}
