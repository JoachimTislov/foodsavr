import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/catalogue/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/utils/expiry_capture.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/views/entry_detail_view.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}

class _Collections extends Mock implements CollectionService {}

class _ExpiryCapture extends Mock implements ExpiryCapture {}

class _CollectionPreferences extends ChangeNotifier
    implements CollectionPreferencesController {
  @override
  int get expiringSoonDays => 5;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BuildContextFake extends Fake implements BuildContext {}

void main() {
  setUpAll(() async {
    registerFallbackValue(_BuildContextFake());
    await setUpLocalizedApp();
  });

  late FakeInventoryApi inventory;
  late _ExpiryCapture capture;
  late _CollectionPreferences preferences;

  setUp(() async {
    await getIt.reset();
    inventory = FakeInventoryApi();
    capture = _ExpiryCapture();
    preferences = _CollectionPreferences();
    final auth = _Auth();
    when(auth.getUserId).thenReturn('user');
    getIt.registerSingleton<InventoryApi>(inventory);
    getIt.registerSingleton<CatalogueApi>(FakeCatalogueApi());
    getIt.registerSingleton<CollectionService>(_Collections());
    getIt.registerSingleton<IAuthService>(auth);
    getIt.registerSingleton<UserErrors>(UserErrors(Logger(level: Level.off)));
    getIt.registerSingleton<CollectionPreferencesController>(preferences);
    getIt.registerSingleton<ExpiryCapture>(capture);
  });

  tearDown(() async {
    preferences.dispose();
    await getIt.reset();
  });

  testWidgets('edit expiry opens camera scan option on OCR-capable devices', (
    tester,
  ) async {
    const owner = OwnerId('user');
    final added = await inventory.addEntry(
      owner,
      product: const ProductSnapshot(
        productId: ProductId('milk'),
        name: 'Milk',
      ),
      quantity: 1,
      operationId: const OperationId('seed-1'),
      expiryDate: DateTime.utc(2026, 12, 20),
    );
    final scanned = DateTime.utc(2026, 12, 28);
    when(() => capture.canScanExpiry()).thenAnswer((_) async => true);
    when(() => capture.scanExpiry(any())).thenAnswer((_) async => scanned);

    await pumpLocalized(
      tester,
      EntryDetailView(ownerId: owner, entryId: added.id),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.event_available));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.event), findsOneWidget);
    expect(find.byIcon(Icons.document_scanner_outlined), findsOneWidget);

    await tester.tap(find.byIcon(Icons.document_scanner_outlined));
    await tester.pumpAndSettle();

    final updated = await inventory.getEntry(owner, added.id);
    expect(updated?.expiryDate, scanned);
  });
}
