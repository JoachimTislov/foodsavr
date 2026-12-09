import 'package:integration_test/integration_test.dart';

import 'auth_test.dart';
import 'firestore_crud_test.dart';
import 'inventory_api_test.dart';

/// Consolidated integration test entrypoint so Android CI compiles, installs,
/// and boots the instrumentation APK once for all suites.
Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerAuthTests();
  registerFirestoreCrudTests();
  await registerInventoryApiContractTests();
}
