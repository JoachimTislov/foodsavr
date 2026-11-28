import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'receipt_photo_reader.dart';

ReceiptPhotoReader createReceiptPhotoReader() => _NoPhotoReader();

class _NoPhotoReader implements ReceiptPhotoReader {
  @override
  bool get isSupported => false;

  @override
  Future<RecognizedText?> read(
    ReceiptPhotoSource source, {
    void Function(double progress)? onProgress,
  }) => throw UnsupportedError('Receipt photos are read only in browsers.');
}
