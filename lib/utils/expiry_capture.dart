import 'package:flutter/material.dart';
import 'package:injectable/injectable.dart';

import '../controllers/collection_preferences_controller.dart';
import '../services/camera_capability.dart';
import '../views/expiry_scan_view.dart';
import 'expiry_date_picker.dart';

/// Captures an expiry date for a product: scanned where the camera can read
/// one, picked on a calendar otherwise.
///
/// Kept apart from [ProductAddHelper] so widgets that only capture an expiry
/// date do not depend on the add-product flow and the views it opens.
@lazySingleton
class ExpiryCapture {
  const ExpiryCapture(this._camera, this._preferences);

  final CameraCapability _camera;
  final CollectionPreferencesController _preferences;

  Future<bool> canScanExpiry() => _camera.hasTextScanner();

  Future<DateTime?> scanExpiry(BuildContext context) =>
      ExpiryScanView.show(context);

  Future<DateTime?> pickExpiry(BuildContext context, DateTime? current) =>
      pickExpiryDate(
        context,
        initialDate: current,
        expiringSoonDays: _preferences.expiringSoonDays,
      );
}
