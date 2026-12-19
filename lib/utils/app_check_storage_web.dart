import 'package:foodsavr/main.dart' show prepareAppCheckStorages;
import 'package:web/web.dart' as web;

void prepareAppCheckStorage({required String? enterpriseSiteKey}) {
  // The storage objects are only touched inside the accessors, so a browser
  // that blocks storage throws within them and the seam in main.dart skips
  // that area instead of aborting startup.
  prepareAppCheckStorages([
    (
      read: (key) => web.window.localStorage.getItem(key),
      remove: (key) => web.window.localStorage.removeItem(key),
    ),
    (
      read: (key) => web.window.sessionStorage.getItem(key),
      remove: (key) => web.window.sessionStorage.removeItem(key),
    ),
  ], enterpriseSiteKey: enterpriseSiteKey);
}
