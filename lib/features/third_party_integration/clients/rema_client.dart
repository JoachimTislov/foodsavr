import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:foodsavr_core/foodsavr_core.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/models/rema/transaction_details_model.dart';
import 'package:foodsavr/features/third_party_integration/models/rema/transaction_head_model.dart';
import 'package:foodsavr/features/third_party_integration/models/rema/transaction_row_model.dart';
import 'package:foodsavr/models/product_model.dart';

import 'base_client.dart';

final class RemaClient extends Client {
  RemaClient(super.logger, super.credentials, super.client)
    : super(
        provider: Provider.rema,
        requestHeaders: {
          'Ocp-Apim-Subscription-Key': dotenv.get('REMA_API_SUB_KEY'),
        },
      );

  Future<List<Product>> getProducts(String userId) async {
    final products = <Product>[];
    final registeredAt = DateTime.now();
    final inferer = ShelfLifeInferer();
    for (var head in await _getTransactions()) {
      final transactions = head.transactions;
      if (transactions != null) {
        for (var transaction in transactions) {
          final id = transaction.id;
          if (id == null) continue;
          final details = await _getTransactionDetails(id);
          for (TransactionRow row in details.rows ?? []) {
            final id = row.productCode;
            final barcode = row.prodtxt3;
            if (id != null && (row.prodtxt1 != null || row.prodtxt2 != null)) {
              final category =
                  inferer.categorize(row.name.toLowerCase()) ??
                  FoodCategory.other;
              final days = inferer.defaultFor(category)!;
              final pieces = row.pieces ?? 1;
              if (pieces <= 0) continue;
              products.add(
                Product(
                  id: id,
                  name: row.name,
                  description: '',
                  receiptChain: 'Rema 1000',
                  receiptLineName: row.name,
                  category: category.name,
                  expiries: [
                    ExpiryEntry(
                      quantity: pieces,
                      estimated: true,
                      registeredAt: registeredAt,
                      expirationDate: registeredAt.add(Duration(days: days)),
                    ),
                  ],
                  userId: userId,
                  barcode: barcode,
                ),
              );
            }
          }
        }
      }
    }
    return products;
  }

  Future<TransactionDetails> _getTransactionDetails(int id) async {
    Map<String, dynamic> data = await fetch('REMA_TRANSACTIONS', '/rows/$id');
    final details = TransactionDetails.fromJson(data);
    return details;
  }

  Future<List<TransactionHead>> _getTransactions() async {
    List<dynamic> data = await fetch('REMA_TRANSACTIONS', '/heads');
    final transactions = data
        .map((json) => TransactionHead.fromJson(json))
        .toList();
    return transactions;
  }
}
