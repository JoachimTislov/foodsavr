import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:injectable/injectable.dart';

/// Camera capability detection and ML Kit barcode frame decoding.
///
/// Live barcode scans resolve exact codes directly through
/// `CatalogApi.lookupBarcode` and `ScanStockService` rather than the
/// text-oriented `IngestionPipeline` (#192).
@injectable
class BarcodeScannerService {
  BarcodeScannerService();

  static bool get supportsCameraScanning =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @visibleForTesting
  static bool? debugSupportsWebScanningOverride;

  /// Whether browsers scan barcodes live, through the web scanner. Text
  /// recognition (expiry dates, receipts) has no web implementation.
  static bool get supportsWebScanning =>
      debugSupportsWebScanningOverride ?? kIsWeb;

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

  // The plugin's default mask includes EAN, UPC, Data Matrix and QR.
  // Its iOS implementation adds masks, so overlapping formats are unsafe.
  BarcodeScanner? _barcodeScanner;

  Future<List<Barcode>> processImage(InputImage inputImage) {
    final scanner = _barcodeScanner ??= BarcodeScanner();
    return scanner.processImage(inputImage);
  }

  Future<void> close() async {
    final scanner = _barcodeScanner;
    _barcodeScanner = null;
    if (scanner != null) {
      await scanner.close();
    }
  }
}
