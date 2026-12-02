import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _Platform implements CameraAccessPlatform {
  _Platform(this.status);

  final CameraAccessStatus status;

  @override
  Future<CameraAccessStatus?> query() async => status;

  @override
  Future<CameraAccessStatus> request() async => status;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    BarcodeScannerService.refreshCameraDetection();
  });

  CameraCapability capability(CameraAccessStatus status) {
    final preference = CameraPreferenceService();
    return CameraCapability(
      preference,
      CameraPermissionService.withPlatform(preference, _Platform(status)),
    );
  }

  test('nothing scans where the platform has no camera support', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final camera = capability(CameraAccessStatus.granted);

    expect(await camera.hasCamera(), kIsWeb);
    expect(await camera.hasTextScanner(), isFalse);
    expect(await camera.canScanReceipts(), kIsWeb);
  });

  test('a disabled camera setting turns native scanning off', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await CameraPreferenceService().setEnabled(false);
    final camera = capability(CameraAccessStatus.granted);

    expect(await camera.hasTextScanner(), isFalse);
    expect(await camera.canScanReceipts(), kIsWeb);
  });
}
