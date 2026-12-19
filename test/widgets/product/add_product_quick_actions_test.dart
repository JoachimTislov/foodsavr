import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/utils/product_add_helper.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/widgets/product/add_product_quick_actions.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/localized_app.dart';

class _MockAdd extends Mock implements ProductAddHelper {}

class _MockImport extends Mock implements QuickImportShopping {}

class _MockCamera extends Mock implements CameraCapability {}

class _FakeContext extends Fake implements BuildContext {}

void main() {
  setUpAll(() async {
    registerFallbackValue(_FakeContext());
    await setUpLocalizedApp();
  });

  late _MockAdd add;
  late _MockImport quickImport;
  late _MockCamera camera;
  late int changes;

  setUp(() {
    add = _MockAdd();
    quickImport = _MockImport();
    camera = _MockCamera();
    changes = 0;
  });

  Future<void> open(
    WidgetTester tester, {
    required bool canScan,
    bool isShoppingList = false,
    FeatureModuleRegistry? modules,
  }) async {
    when(() => camera.hasCamera()).thenAnswer((_) async => canScan);
    when(() => camera.canScanReceipts()).thenAnswer((_) async => canScan);
    final page = Scaffold(
      body: AddProductQuickActions(
        productAdd: add,
        quickImport: quickImport,
        camera: camera,
        collectionId: 'c-1',
        isShoppingList: isShoppingList,
        onChanged: () async => changes++,
        child: const Text('plus'),
      ),
    );
    await pumpLocalized(
      tester,
      modules == null
          ? page
          : FeatureModuleScope(modules: modules, child: page),
    );
    await tester.longPress(find.text('plus'));
    await tester.pumpAndSettle();
  }

  testWidgets('offers every way to register with a camera', (tester) async {
    await open(tester, canScan: true);

    for (final label in [
      'Add manually',
      'Scan barcode',
      'Register expiry dates',
      'Scan receipt',
      'Import shopping list',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
  });

  /// The bundled catalog with the Remote Config [key] switched off.
  FeatureModuleRegistry without(String key) => FeatureModuleRegistry.parse(
    File(featureModuleCatalogAsset).readAsStringSync(),
    remoteEnabled: (candidate) => candidate != key,
  );

  const labels = [
    'Add manually',
    'Scan barcode',
    'Register expiry dates',
    'Scan receipt',
    'Import shopping list',
  ];
  for (final (key, hidden) in [
    ('module_barcode_scan', 'Scan barcode'),
    ('module_expiry_tracking', 'Register expiry dates'),
    ('module_receipt_scan', 'Scan receipt'),
    ('module_shopping_lists', 'Import shopping list'),
  ]) {
    testWidgets('switching off $key hides only $hidden', (tester) async {
      await open(tester, canScan: true, modules: without(key));

      for (final label in labels) {
        expect(
          find.text(label),
          label == hidden ? findsNothing : findsOneWidget,
        );
      }
    });
  }

  testWidgets('hides the scanners without a camera', (tester) async {
    await open(tester, canScan: false);

    expect(find.text('Add manually'), findsOneWidget);
    expect(find.text('Scan barcode'), findsNothing);
    expect(find.text('Scan receipt'), findsNothing);
  });

  testWidgets('a shopping list offers no barcode stock flow', (tester) async {
    await open(tester, canScan: true, isShoppingList: true);

    expect(find.text('Add manually'), findsOneWidget);
    expect(find.text('Scan barcode'), findsNothing);
  });

  testWidgets('an inventory adds to itself and reloads', (tester) async {
    when(
      () => add.addManually(any(), collectionId: 'c-1'),
    ).thenAnswer((_) async => true);
    await open(tester, canScan: false);

    await tester.tap(find.text('Add manually'));
    await tester.pumpAndSettle();

    expect(changes, 1);
  });

  testWidgets('a shopping list is the import target, not the expiry one', (
    tester,
  ) async {
    when(
      () => quickImport.show(any(), collectionId: 'c-1'),
    ).thenAnswer((_) async => false);
    when(() => add.startExpiryFirstFlow(any())).thenAnswer((_) async => false);
    await open(tester, canScan: false, isShoppingList: true);

    await tester.tap(find.text('Import shopping list'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('plus'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Register expiry dates'));
    await tester.pumpAndSettle();

    verify(() => quickImport.show(any(), collectionId: 'c-1')).called(1);
    verify(() => add.startExpiryFirstFlow(any())).called(1);
    expect(changes, 0);
  });
}
