import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/utils/expiry_capture.dart';
import 'package:foodsavr/views/batch_expiry_view.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:mocktail/mocktail.dart';

import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

class _ExpiryCapture extends Mock implements ExpiryCapture {
  _ExpiryCapture({required this.available});

  final bool available;
  final scannedDate = DateTime(2027, 2, 3);

  @override
  Future<bool> canScanExpiry() async => available;

  @override
  Future<DateTime?> scanExpiry(BuildContext context) async => scannedDate;
}

void main() {
  late AddProductHarness harness;
  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

  setUpAll(setUpLocalizedApp);

  setUp(() async {
    harness = AddProductHarness();
    await harness.register();
    const owner = OwnerId('user');
    const milk = CatalogueEntry(id: 'p1', ownerId: owner, name: 'Milk');
    harness.catalogue.personal['user'] = {'p1': milk};
    await harness.inventory.addEntry(
      owner,
      product: milk.toSnapshot(),
      quantity: 1,
      operationId: const OperationId('seed-milk'),
    );
  });

  tearDown(() => getIt.reset());

  for (final cameraAvailable in [true, false]) {
    testWidgets('batch expiry camera available = $cameraAvailable', (
      tester,
    ) async {
      final capture = _ExpiryCapture(available: cameraAvailable);
      if (getIt.isRegistered<ExpiryCapture>()) {
        await getIt.unregister<ExpiryCapture>();
      }
      getIt.registerSingleton<ExpiryCapture>(capture);
      harness.useTallWindow(tester);
      await pumpLocalized(tester, const BatchExpiryView());
      await tester.enterText(find.byType(TextField), 'mil');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Milk'));
      await tester.pumpAndSettle();

      final scan = find.text('Scan Expiry');
      expect(scan, cameraAvailable ? findsOneWidget : findsNothing);
      expect(find.text('Set expiry date'), findsOneWidget);
      if (cameraAvailable) {
        await tester.tap(scan);
        await tester.pumpAndSettle();
        expect(find.text('Feb 3, 2027'), findsOneWidget);

        await tester.tap(find.text('Save and add next'));
        await tester.pumpAndSettle();
        final stored = await harness.inventory.listEntries(
          const OwnerId('user'),
        );
        final dated = stored.where((entry) => entry.expiryDate != null).single;
        expect(dated.expiryDate, DateTime.utc(2027, 2, 3));
        expect(dated.quantity, 1);
        final stocked = await getIt<OwnedStock>().list('user');
        expect(stocked.single.quantity, 2);
        expect(stocked.single.expiries.single.quantity, 1);
      }
    }, variant: desktop);
  }

  testWidgets('an existing product gets an expiry and is listed', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    await pumpLocalized(tester, const BatchExpiryView());

    await tester.enterText(find.byType(TextField), 'mil');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Set expiry date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Increase quantity'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save and add next'));
    await tester.pumpAndSettle();

    final stored = await harness.inventory.listEntries(const OwnerId('user'));
    final dated = stored.where((entry) => entry.expiryDate != null).single;
    expect(dated.product.productId.value, 'p1');
    expect(dated.quantity, 2);
    final stocked = await getIt<OwnedStock>().list('user', forceRefresh: true);
    expect(stocked.single.quantity, 3);
    expect(stocked.single.expiries.single.quantity, 2);
    expect(find.text('Registered this session'), findsOneWidget);
    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Set expiry date'), findsNothing);
  }, variant: desktop);

  testWidgets('a new product is created with the expiry and its inventory', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    await pumpLocalized(tester, const BatchExpiryView(collectionId: 'inv'));

    await tester.enterText(find.byType(TextField), 'Oat drink');
    await tester.pumpAndSettle();
    await tester.tap(find.text('New product «Oat drink»'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set expiry date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save and add next'));
    await tester.pumpAndSettle();

    final created = harness.catalogue.personal['user']!.values
        .where((entry) => entry.name == 'Oat drink')
        .single;
    expect(created.name, 'Oat drink');
    expect(created.id, isNotEmpty);
    final stock = await harness.inventory.listEntries(const OwnerId('user'));
    final oat = stock
        .where((entry) => entry.product.name == 'Oat drink')
        .single;
    expect(oat.product.productId.value, created.id);
    expect(oat.quantity, greaterThan(0));
    final stocked = await getIt<OwnedStock>().list('user', forceRefresh: true);
    final row = stocked.where((item) => item.name == 'Oat drink').single;
    expect(row.quantity, oat.quantity);
    expect(row.expiries.single.quantity, oat.quantity);
    expect(find.text('Registered this session'), findsOneWidget);
  }, variant: desktop);

  for (final scanning in [true, false]) {
    testWidgets('barcode scanning is offered = $scanning', (tester) async {
      harness.mockDeviceCamera(tester);
      harness.useTallWindow(tester);
      final catalog = File(featureModuleCatalogAsset).readAsStringSync();
      final modules = FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (key) => scanning || key != 'module_barcode_scan',
      );
      // Opened above the app, the session keeps the caller's modules.
      await pumpLocalized(
        tester,
        FeatureModuleScope(
          modules: modules,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => BatchExpiryView.show(context),
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();

      expect(find.byType(BatchExpiryView), findsOneWidget);
      expect(
        find.text('Scan product'),
        scanning ? findsOneWidget : findsNothing,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
