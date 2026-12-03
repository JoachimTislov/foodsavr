import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/widgets/product/product_lookup_panel.dart';

class _UnusedProductService extends Fake implements ProductService {}

class _UnusedAuthService extends Fake implements IAuthService {}

void main() {
  testWidgets('search stays disabled for a query too short to look up', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProductLookupPanel(
            productService: _UnusedProductService(),
            authService: _UnusedAuthService(),
            onCandidate: (_) {},
            onKeepBarcode: (_) {},
            keepBarcodeLabel: 'Keep',
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'a');
    await tester.pump();

    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNull,
    );
  });
}
