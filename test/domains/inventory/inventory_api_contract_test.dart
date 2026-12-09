import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:foodsavr/domains/inventory/src/firestore_inventory_api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';

import '../../../integration_test/inventory_api_contract.dart';

void main() {
  runInventoryApiContractTests(
    'FakeInventoryApi',
    () async => FakeInventoryApi(),
  );

  runInventoryApiContractTests('FirestoreInventoryApi', () async {
    final firestore = FakeFirebaseFirestore();
    return FirestoreInventoryApi(firestore);
  });
}
