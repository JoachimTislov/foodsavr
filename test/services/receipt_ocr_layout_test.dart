import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/services/receipt_ocr/ocr_page_layout.dart';
import 'package:receipt_recognition/receipt_recognition.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the receipt parser reads real browser reader output', () async {
    // Produced by tesseract.js 7.0.0 from a rendered Norwegian receipt.
    final page =
        jsonDecode(
              File('test/fixtures/receipt_ocr_page.json').readAsStringSync(),
            )
            as Map<String, dynamic>;

    final receipt = await ReceiptTextProcessor.processText(
      recognizedTextFromOcrPage(page),
      ReceiptOptions.defaults(),
    );

    for (final position in receipt.positions) {
      printOnFailure(
        '${position.product.formattedValue} ${position.price.value}',
      );
    }
    // The parser itself drops the fifth item, "EGG 12PK"; the photo screen
    // flags the difference to the total.
    expect(receipt.positions.map((p) => p.price.value), [
      21.9,
      34.5,
      18.4,
      89.0,
    ]);
    expect(receipt.total?.value, 209.7);
  });
}
