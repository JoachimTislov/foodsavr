import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/main.dart';

void main() {
  const typeKey = 'FlutterFire-[DEFAULT]-recaptchaType';
  const siteKey = 'FlutterFire-[DEFAULT]-recaptchaSiteKey';

  /// Accessors of a storage area the browser blocks: reading
  /// `window.localStorage` itself raises a SecurityError.
  AppCheckStorageAccess blockedStorage() => (
    read: (key) => throw StateError('SecurityError: storage is blocked'),
    remove: (key) => throw StateError('SecurityError: storage is blocked'),
  );

  /// Accessors of a reachable storage area backed by [map].
  AppCheckStorageAccess mapStorage(Map<String, String> map) =>
      (read: (key) => map[key], remove: map.remove);

  group('prepareAppCheckStorages (web startup storage check)', () {
    test('a blocked storage does not abort startup', () {
      expect(
        () => prepareAppCheckStorages([
          blockedStorage(),
          blockedStorage(),
        ], enterpriseSiteKey: 'site-key'),
        returnsNormally,
      );
    });

    test('a blocked storage is skipped while a reachable one is migrated', () {
      final reachable = <String, String>{
        typeKey: 'recaptcha-v3',
        siteKey: 'old-key',
        'firebase:authUser': 'signed-in-user',
      };

      expect(
        () => prepareAppCheckStorages([
          blockedStorage(),
          mapStorage(reachable),
        ], enterpriseSiteKey: 'new-key'),
        returnsNormally,
      );

      expect(reachable, {'firebase:authUser': 'signed-in-user'});
    });

    test('matching enterprise settings survive on a reachable storage', () {
      final reachable = <String, String>{
        typeKey: 'enterprise',
        siteKey: 'same-key',
      };

      prepareAppCheckStorages([
        blockedStorage(),
        mapStorage(reachable),
      ], enterpriseSiteKey: 'same-key');

      expect(reachable, {typeKey: 'enterprise', siteKey: 'same-key'});
    });

    test('an empty storage list is a no-op like the mobile stub', () {
      expect(
        () => prepareAppCheckStorages(const [], enterpriseSiteKey: 'site-key'),
        returnsNormally,
      );
    });
  });
}
