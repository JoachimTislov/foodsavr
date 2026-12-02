import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import 'barcode_scanner_service.dart';
import 'camera_permission_service.dart';
import 'camera_preference_service.dart';

/// Whether this device can scan with its camera and the user allows it.
@lazySingleton
class CameraCapability {
  const CameraCapability(this._preference, this._permission);

  final CameraPreferenceService _preference;
  final CameraPermissionService _permission;

  /// Whether this device can scan barcodes with a camera and the user allows
  /// it. The setting is read on every call; the native hardware is detected
  /// once and cached. A denied browser permission still counts, so the scanner
  /// can explain how to grant it.
  Future<bool> hasCamera() async {
    if (BarcodeScannerService.supportsWebScanning) return _webCameraUsable();
    return hasTextScanner();
  }

  /// Whether receipts can be scanned: from a photo in browsers, whose screen
  /// explains a disabled camera setting, and live in the native apps.
  Future<bool> canScanReceipts() async =>
      BarcodeScannerService.supportsWebScanning || await hasTextScanner();

  /// Whether live text recognition can use the camera. Native only: ML Kit
  /// text recognition does not run in browsers.
  Future<bool> hasTextScanner() async {
    if (!BarcodeScannerService.supportsCameraScanning ||
        !await _cameraAllowed()) {
      return false;
    }
    return BarcodeScannerService.hasHardware();
  }

  Future<bool> _webCameraUsable() async {
    final status = await _permission.check();
    return switch (status) {
      CameraAccessStatus.noCamera ||
      CameraAccessStatus.unsupported ||
      CameraAccessStatus.insecureContext ||
      CameraAccessStatus.disabledInSettings => false,
      _ => true,
    };
  }

  Future<bool> _cameraAllowed() async {
    try {
      return await _preference.isEnabled();
    } catch (error) {
      debugPrint('Could not read the camera setting: $error');
      return true;
    }
  }
}
