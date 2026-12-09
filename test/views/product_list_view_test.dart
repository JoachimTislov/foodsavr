import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/views/product_list_view.dart';
import 'package:foodsavr/views/receipt_scan_view.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/feature_modules.dart';
import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

void main() {
  late AddProductHarness harness;

  setUpAll(setUpLocalizedApp);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    harness = AddProductHarness();
    await harness.register();
  });
  tearDown(() => getIt.reset());

  /// The bundled catalog with the Remote Config [key] switched off.
  FeatureModuleRegistry without(String key) => FeatureModuleRegistry.parse(
    File(featureModuleCatalogAsset).readAsStringSync(),
    remoteEnabled: (candidate) => candidate != key,
  );

  Future<void> pump(WidgetTester tester, FeatureModuleRegistry modules) async {
    harness.mockDeviceCamera(tester);
    harness.useTallWindow(tester);
    await pumpLocalized(
      tester,
      FeatureModuleScope(modules: modules, child: const ProductListView()),
    );
  }

  Future<void> pumpLive(WidgetTester tester, FeatureModuleResolver resolver) {
    harness.mockDeviceCamera(tester);
    harness.useTallWindow(tester);
    return pumpLocalized(
      tester,
      FeatureModuleResolverScope(
        resolver: resolver,
        child: const ProductListView(),
      ),
    );
  }

  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('offers both scanners while their modules are on', (
    tester,
  ) async {
    await pump(tester, without('none'));

    expect(find.text('Scan Receipt'), findsOneWidget);
    expect(find.text('Scan Barcode'), findsOneWidget);
  }, variant: android);

  testWidgets('receipt scanning off hides only the receipt button', (
    tester,
  ) async {
    await pump(tester, without('module_receipt_scan'));

    expect(find.text('Scan Receipt'), findsNothing);
    expect(find.text('Scan Barcode'), findsOneWidget);
  }, variant: android);

  testWidgets('barcode scanning off turns the scan button into Add', (
    tester,
  ) async {
    await pump(tester, without('module_barcode_scan'));

    expect(find.text('Scan Barcode'), findsNothing);
    expect(find.text('Scan Receipt'), findsOneWidget);
    expect(find.byIcon(Icons.qr_code_scanner), findsNothing);
  }, variant: android);

  testWidgets('hiding receipt scanning removes the receipt button at once', (
    tester,
  ) async {
    final resolver = liveResolver();
    await pumpLive(tester, resolver);
    expect(find.text('Scan Receipt'), findsOneWidget);

    await resolver.setHidden(FeatureModuleIds.receiptScan, true);
    await tester.pumpAndSettle();

    expect(find.text('Scan Receipt'), findsNothing);
    expect(find.byType(ReceiptScanView), findsNothing);
    expect(find.text('Scan Barcode'), findsOneWidget);
  }, variant: android);
}
