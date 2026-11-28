import 'dart:convert';
import 'dart:js_interop';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'ocr_page_layout.dart';
import 'receipt_photo_reader.dart';

/// Defined in `web/receipt_ocr.js`.
@JS('lettmatReceiptOcr.read')
external JSPromise<JSString?> _read(String source, JSFunction onProgress);

ReceiptPhotoReader createReceiptPhotoReader() => _BrowserPhotoReader();

class _BrowserPhotoReader implements ReceiptPhotoReader {
  @override
  bool get isSupported => true;

  @override
  Future<RecognizedText?> read(
    ReceiptPhotoSource source, {
    void Function(double progress)? onProgress,
  }) async {
    void report(JSNumber progress) => onProgress?.call(progress.toDartDouble);
    final page = await _read(source.name, report.toJS).toDart;
    return page == null
        ? null
        : recognizedTextFromOcrPage(
            jsonDecode(page.toDart) as Map<String, dynamic>,
          );
  }
}
