import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/inventory/src/firestore_inventory_api.dart';
import 'package:integration_test/integration_test.dart';

import 'inventory_api_contract.dart';
import 'test_harness.dart';

Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  await registerInventoryApiContractTests();
}

/// The InventoryApi contract suite against the Firestore emulator: the same
/// behavior the unit suites prove over the fake and fake_cloud_firestore,
/// this time through the real security rules (#771).
Future<void> registerInventoryApiContractTests() async {
  // The suite signs its own user in, on its own app instance, so the run
  // works alone and next to the other consolidated suites.
  final app = await Firebase.initializeApp(
    name: 'inventory-contract',
    options: emulatorTestOptions,
  );
  final auth = FirebaseAuth.instanceFor(app: app);
  await auth.useAuthEmulator(emulatorHost, authEmulatorPort);
  await auth.signInAnonymously();
  final owner = OwnerId(auth.currentUser!.uid);
  final firestore = FirebaseFirestore.instanceFor(app: app);
  firestore.useFirestoreEmulator(emulatorHost, firestoreEmulatorPort);

  tearDown(() async {
    // The suite's product carries stock from test to test; the emulator's
    // admin endpoint removes it, and each test starts from zero. Effect
    // documents stay: their operation ids are unique per test.
    await deleteEmulatorFixture('products/${milk.productId.value}');
  });

  runInventoryApiContractTests(
    'Firestore emulator',
    () async => FirestoreInventoryApi(firestore),
    owner: owner,
  );
}
