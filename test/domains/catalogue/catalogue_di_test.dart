import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/catalogue/src/firestore_catalogue_api.dart';
import 'package:foodsavr/domains/catalogue/src/off_lookup_provider.dart';
import 'package:foodsavr/injection.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await getIt.reset();
    await configureDependencies();
    // Only the persistence backend is swapped for a fake: every generated
    // registration the composition resolves stays the real one.
    getIt.registerLazySingleton<FirebaseFirestore>(FakeFirebaseFirestore.new);
  });

  tearDown(() => getIt.reset());

  test('configureDependencies resolves the catalogue domain cleanly', () async {
    final api = getIt<CatalogueApi>();
    expect(api, isA<FirestoreCatalogueApi>());

    final provider = getIt<CatalogueLookupProvider>(
      instanceName: 'openfoodfacts',
    );
    expect(provider, isA<OpenFoodFactsLookupProvider>());

    // The resolved graph really works: a save reaches the backend the adapter
    // was handed and reads back through the api.
    final saved = await api.savePersonal(
      CatalogueEntry(
        id: 'e-1',
        ownerId: const OwnerId('owner-1'),
        name: 'Milk',
        barcode: '4006381333931',
      ),
    );
    expect(await api.getPersonal(const OwnerId('owner-1'), 'e-1'), saved);
  });
}
