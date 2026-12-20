/// Remove incompatible FlutterFire settings before Firebase restores App Check.
void migrateAppCheckSettings(
  String? Function(String) read,
  void Function(String) remove, {
  required String? enterpriseSiteKey,
}) {
  const typeKey = 'FlutterFire-[DEFAULT]-recaptchaType';
  const siteKey = 'FlutterFire-[DEFAULT]-recaptchaSiteKey';
  if (enterpriseSiteKey != null &&
      read(typeKey) == 'enterprise' &&
      read(siteKey) == enterpriseSiteKey) {
    return;
  }
  remove(typeKey);
  remove(siteKey);
}

/// Read/remove accessors of one browser storage area. Either may throw when
/// the browser blocks storage (reading `window.localStorage` itself raises a
/// SecurityError).
typedef AppCheckStorageAccess = ({
  String? Function(String key) read,
  void Function(String key) remove,
});

/// Migrates the persisted App Check settings in every [storages] area,
/// skipping an area whose accessors throw.
///
/// The seam lives here, not in main.dart or the `*_web.dart` implementation,
/// so the VM test runner can drive it and the conditional storage import stays
/// acyclic: a browser that blocks storage degrades to the same
/// user-reachable state the mobile no-op stub allows instead of aborting web
/// startup.
void prepareAppCheckStorages(
  List<AppCheckStorageAccess> storages, {
  required String? enterpriseSiteKey,
}) {
  for (final storage in storages) {
    try {
      migrateAppCheckSettings(
        storage.read,
        storage.remove,
        enterpriseSiteKey: enterpriseSiteKey,
      );
    } catch (_) {
      // Blocked storage: skip this area and keep starting up.
    }
  }
}
