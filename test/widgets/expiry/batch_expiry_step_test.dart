import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/batch_expiry_controller.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/utils/expiry_capture.dart';
import 'package:foodsavr/widgets/expiry/batch_expiry_step.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/add_product_harness.dart';
import '../../support/localized_app.dart';

class _ExpiryCapture extends Mock implements ExpiryCapture {
  @override
  Future<bool> canScanExpiry() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(setUpLocalizedApp);

  testWidgets('a receipt line outside the three suggestions can be selected', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final harness = AddProductHarness();
    await harness.register();
    addTearDown(getIt.reset);
    const owner = OwnerId('user');
    final known = CatalogueEntry(
      id: 'known',
      ownerId: owner,
      name: 'Milk',
      barcode: '7038010000065',
    );
    final lines = [
      for (final name in ['Coffee', 'Bread', 'Apple', 'Milk'])
        CatalogueEntry(id: name, ownerId: owner, name: name),
    ];
    harness.catalogue.personal['user'] = {
      for (final entry in [known, ...lines]) entry.id: entry,
    };
    for (final entry in [known, ...lines]) {
      await harness.inventory.addEntry(
        owner,
        product: entry.toSnapshot(),
        quantity: 1,
        operationId: OperationId('seed-${entry.id}'),
      );
    }
    for (final line in lines) {
      harness.receiptLines.track(
        productId: line.id,
        lineName: line.name,
        units: 1,
        chain: 'Store A',
      );
    }
    final controller = BatchExpiryController(
      catalogue: getIt(),
      inventory: getIt(),
      preferences: getIt(),
      auth: getIt(),
      receiptLines: harness.receiptLines,
    );
    addTearDown(controller.dispose);
    await controller.load();
    await controller.handleScan('7038010000065', 'en');
    final hidden = controller.openReceiptLines.firstWhere(
      (line) => !controller.receiptCandidates.contains(line),
    );

    await pumpLocalized(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: BatchExpiryStep(
            controller: controller,
            expiryCapture: _ExpiryCapture(),
            onSave: () {},
          ),
        ),
      ),
    );

    expect(find.text(hidden.name), findsNothing);
    await tester.tap(find.text('More receipt lines'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(hidden.name));
    await tester.pumpAndSettle();

    expect(controller.selected, hidden);
    expect(controller.receiptBarcode, '7038010000065');
  });
}
