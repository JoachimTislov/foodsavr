import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'receipt_photo_reader_stub.dart'
    if (dart.library.js_interop) 'receipt_photo_reader_web.dart';

enum ReceiptPhotoSource { camera, gallery }

/// Reads the text of a receipt photo where the live scanner cannot run.
abstract interface class ReceiptPhotoReader {
  factory ReceiptPhotoReader() => createReceiptPhotoReader();

  /// True in browsers; the native apps scan the camera feed live.
  bool get isSupported;

  /// Asks for a photo and reads it; null when none was chosen. It must be
  /// called straight from a tap, or the browser refuses to open the camera.
  /// [onProgress] reports reading progress from 0 to 1.
  Future<RecognizedText?> read(
    ReceiptPhotoSource source, {
    void Function(double progress)? onProgress,
  });
}
