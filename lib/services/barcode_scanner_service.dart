import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:injectable/injectable.dart';

@injectable
class BarcodeScannerService {
  static bool get supportsCameraScanning =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Whether browsers scan barcodes live, through the web scanner. Text
  /// recognition (expiry dates, receipts) has no web implementation.
  static bool get supportsWebScanning => kIsWeb;

  /// Whether a live barcode scanner exists on this platform.
  static bool get supportsLiveScanning =>
      supportsCameraScanning || supportsWebScanning;

  static Future<CameraDescription?> findCamera() async {
    if (!supportsCameraScanning) return null;

    final cameras = await availableCameras();
    return cameras
            .where((camera) => camera.lensDirection == CameraLensDirection.back)
            .firstOrNull ??
        cameras.firstOrNull;
  }

  static Future<bool>? _hasHardware;

  /// Whether a camera exists, detected once and cached until
  /// [refreshCameraDetection].
  static Future<bool> hasHardware() => _hasHardware ??= _detectHardware();

  static Future<bool> _detectHardware() async {
    try {
      return await findCamera() != null;
    } catch (_) {
      // A failed detection may succeed later; do not remember it.
      _hasHardware = null;
      return false;
    }
  }

  /// Detects the camera again on the next [hasHardware], for example on a retry.
  static void refreshCameraDetection() => _hasHardware = null;

  /// Formats the camera already accepts, plus Data Matrix and QR so a GS1
  /// code is read. [BarcodeFormat.all] stays first: it is the previous
  /// default, and the two named formats are included on top of it.
  static const formats = <BarcodeFormat>[
    BarcodeFormat.all,
    BarcodeFormat.dataMatrix,
    BarcodeFormat.qrCode,
  ];

  final BarcodeScanner _barcodeScanner = BarcodeScanner(formats: formats);

  Future<List<Barcode>> processImage(InputImage inputImage) =>
      _barcodeScanner.processImage(inputImage);

  Future<void> close() => _barcodeScanner.close();
}
