import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/models/rema/transaction_details_model.dart';
import 'package:foodsavr/features/third_party_integration/models/rema/transaction_head_model.dart';

import 'base_client.dart';

final class RemaClient extends Client {
  RemaClient(super.logger, super.credentials, super.client)
    : super(
        provider: Provider.rema,
        requestHeaders: {
          'Ocp-Apim-Subscription-Key': dotenv.get('REMA_API_SUB_KEY'),
        },
      );

  /// Throws [SourceException].
  Future<List<TransactionHead>> getTransactions() async {
    final data = await fetch('REMA_TRANSACTIONS', '/heads');
    return _parse(
      () => [
        for (final json in data as List<dynamic>)
          TransactionHead.fromJson(json as Map<String, dynamic>),
      ],
    );
  }

  /// Throws [SourceException].
  Future<TransactionDetails> getTransactionDetails(int id) async {
    final data = await fetch('REMA_TRANSACTIONS', '/rows/$id');
    return _parse(
      () => TransactionDetails.fromJson(data as Map<String, dynamic>),
    );
  }

  /// A body of the wrong shape is a schema change, not a crash.
  T _parse<T>(T Function() parse) {
    try {
      return parse();
    } on TypeError catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }
  }
}
