import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/stock_lookup_service.dart';
import 'package:foodsavr/widgets/inventory/stock_lookup_panel.dart';
import 'package:intl/intl.dart';

import '../../support/localized_app.dart';

class _AuthService extends Fake implements IAuthService {
  @override
  String? getUserId() => 'user';
}

const _owner = OwnerId('user');
const _milk = ProductSnapshot(
  productId: ProductId('milk'),
  name: 'Milk',
  barcode: '1234567',
);

Future<FakeInventoryApi> _seededInventory() async {
  final inventory = FakeInventoryApi();
  await inventory.addEntry(
    _owner,
    product: _milk,
    quantity: 2,
    operationId: const OperationId('undated'),
  );
  await inventory.addEntry(
    _owner,
    product: _milk,
    quantity: 1,
    operationId: const OperationId('later'),
    expiryDate: DateTime.utc(2027, 5, 1),
  );
  await inventory.addEntry(
    _owner,
    product: _milk,
    quantity: 1,
    operationId: const OperationId('soonest'),
    expiryDate: DateTime.utc(2027, 3, 1),
  );
  inventory.appliedCommands.clear();
  return inventory;
}

Future<void> _pumpPanel(
  WidgetTester tester,
  FakeInventoryApi inventory, {
  required VoidCallback onAdd,
  String language = 'en',
  double width = 390,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await pumpLocalized(
    tester,
    Scaffold(
      body: SingleChildScrollView(
        child: StockLookupPanel(
          lookup: StockLookupService(inventory),
          authService: _AuthService(),
          onAdd: onAdd,
        ),
      ),
    ),
    language: language,
  );
}

Future<void> _lookUp(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.pump();
  await tester.tap(find.byType(IconButton));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(setUpLocalizedApp);

  testWidgets(
    'a barcode match shows quantity and soonest expiry without add-stock',
    (tester) async {
      final inventory = await _seededInventory();
      var adds = 0;
      await _pumpPanel(tester, inventory, onAdd: () => adds++);

      await _lookUp(tester, '1234567');

      expect(find.text('Milk'), findsOneWidget);
      expect(find.text('4 in stock'), findsOneWidget);
      expect(
        find.text(
          'Soonest expiry: ${DateFormat.MMMd().format(DateTime.utc(2027, 3, 1))}',
        ),
        findsOneWidget,
      );
      // Each in-stock batch's expiry is listed.
      expect(
        find.text(
          '1 × until ${DateFormat.MMMd().format(DateTime.utc(2027, 3, 1))}',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          '1 × until ${DateFormat.MMMd().format(DateTime.utc(2027, 5, 1))}',
        ),
        findsOneWidget,
      );
      // The lookup wrote nothing.
      expect(inventory.appliedCommands, isEmpty);
      expect(adds, 0);
    },
  );

  testWidgets('a name match shows quantity and soonest expiry', (tester) async {
    final inventory = await _seededInventory();
    await _pumpPanel(tester, inventory, onAdd: () {});

    await _lookUp(tester, 'milk');

    expect(find.text('4 in stock'), findsOneWidget);
    expect(inventory.appliedCommands, isEmpty);
  });

  testWidgets('no match shows "Not registered" and never "missing"', (
    tester,
  ) async {
    final inventory = await _seededInventory();
    await _pumpPanel(tester, inventory, onAdd: () {});

    // A barcode that only a catalog product could have still has no
    // registered inventory.
    await _lookUp(tester, '9999999');

    expect(find.text('Not registered'), findsOneWidget);
    expect(
      find.textContaining(RegExp('missing', caseSensitive: false)),
      findsNothing,
    );
    expect(inventory.appliedCommands, isEmpty);
  });

  testWidgets('no match is localized in nb', (tester) async {
    final inventory = await _seededInventory();
    await _pumpPanel(tester, inventory, onAdd: () {}, language: 'nb');

    await _lookUp(tester, 'yogurt');

    expect(find.text('Ikke registrert'), findsOneWidget);
    expect(
      find.textContaining(RegExp('missing', caseSensitive: false)),
      findsNothing,
    );
    expect(inventory.appliedCommands, isEmpty);
  });

  testWidgets('adding is an explicit action and the lookup writes nothing', (
    tester,
  ) async {
    final inventory = await _seededInventory();
    var adds = 0;
    await _pumpPanel(tester, inventory, onAdd: () => adds++);

    await _lookUp(tester, '9999999');
    expect(find.text('Not registered'), findsOneWidget);
    expect(adds, 0);
    expect(inventory.appliedCommands, isEmpty);

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(adds, 1);
    expect(inventory.appliedCommands, isEmpty);
  });

  testWidgets('narrow width at 2x text scale does not overflow', (
    tester,
  ) async {
    final inventory = await _seededInventory();
    await _pumpPanel(
      tester,
      inventory,
      onAdd: () {},
      width: 320,
      textScale: 2.0,
    );

    await _lookUp(tester, '1234567');

    expect(find.text('4 in stock'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
